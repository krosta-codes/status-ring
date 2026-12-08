import Foundation

/// Command for switching Low Power Mode through a passwordless sudoers rule (plan D2).
enum LowPowerCommand {
    static let sudoPath = "/usr/bin/sudo"
    static let pmsetPath = "/usr/bin/pmset"
    static let pmsetFlag = "-a"
    static let pmsetSetting = "lowpowermode"

    static func executable() -> String { sudoPath }

    static func arguments(target: Bool) -> [String] {
        ["-n", pmsetPath, pmsetFlag, pmsetSetting, target ? "1" : "0"]
    }
}

struct LowPowerRunOutput: Equatable {
    var exitCode: Int32
    var stderr: String
    var timedOut: Bool = false
}

enum LowPowerCommandResult: Equatable {
    case success
    case needsSetup
    case timeout
    case failure(message: String)

    static func classify(_ output: LowPowerRunOutput) -> LowPowerCommandResult {
        if output.timedOut { return .timeout }
        if output.exitCode == 0 { return .success }
        let text = output.stderr.lowercased()
        if text.contains("a password is required")
            || text.contains("not allowed")
            || text.contains("may not run sudo")
            || text.contains("no tty present") {
            return .needsSetup
        }
        let trimmed = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return .failure(message: trimmed.isEmpty ? "exit \(output.exitCode)" : trimmed)
    }
}

protocol LowPowerCommandRunning {
    /// Runs the executable off the caller's thread and calls back once, with a hard timeout.
    func run(executable: String, arguments: [String], timeout: TimeInterval,
             completion: @escaping (LowPowerRunOutput) -> Void)
}

struct ProcessLowPowerCommandRunner: LowPowerCommandRunning {
    func run(executable: String, arguments: [String], timeout: TimeInterval,
             completion: @escaping (LowPowerRunOutput) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            let errPipe = Pipe()
            process.standardError = errPipe

            let done = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in done.signal() }
            do {
                try process.run()
            } catch {
                completion(LowPowerRunOutput(exitCode: -1, stderr: error.localizedDescription))
                return
            }
            var timedOut = false
            if done.wait(timeout: .now() + timeout) == .timedOut {
                timedOut = true
                process.terminate()
                _ = done.wait(timeout: .now() + 2)
            }
            let data = errPipe.fileHandleForReading.readDataToEndOfFile()
            let stderr = String(data: data, encoding: .utf8) ?? ""
            completion(LowPowerRunOutput(
                exitCode: timedOut ? -1 : process.terminationStatus,
                stderr: stderr,
                timedOut: timedOut
            ))
        }
    }
}

enum LowPowerToggleOutcome: Equatable {
    case confirmed
    case needsSetup
    case timeout
    case failure(message: String)
}

@MainActor
final class LowPowerModeController {
    private(set) var isPending = false {
        didSet { if oldValue != isPending { onPendingChange?(isPending) } }
    }
    var onPendingChange: ((Bool) -> Void)?

    private let runner: LowPowerCommandRunning
    private let isEnabled: () -> Bool
    private let notificationCenter: NotificationCenter
    private let timeout: TimeInterval
    private var observer: NSObjectProtocol?
    private var timeoutTask: Task<Void, Never>?
    private var completion: ((LowPowerToggleOutcome) -> Void)?
    private var target = false

    init(runner: LowPowerCommandRunning = ProcessLowPowerCommandRunner(),
         isEnabled: @escaping () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled },
         notificationCenter: NotificationCenter = .default,
         timeout: TimeInterval = 10) {
        self.runner = runner
        self.isEnabled = isEnabled
        self.notificationCenter = notificationCenter
        self.timeout = timeout
    }

    /// Switches to the inverse of the current state. Ignored while a toggle is pending.
    /// `completion` runs on the main actor exactly once.
    func toggle(completion: ((LowPowerToggleOutcome) -> Void)? = nil) {
        guard !isPending else { return }
        target = !isEnabled()
        self.completion = completion
        isPending = true
        runner.run(executable: LowPowerCommand.executable(),
                   arguments: LowPowerCommand.arguments(target: target),
                   timeout: timeout) { [weak self] output in
            Task { @MainActor in self?.handle(output) }
        }
    }

    private func handle(_ output: LowPowerRunOutput) {
        guard isPending else { return }
        switch LowPowerCommandResult.classify(output) {
        case .success: awaitConfirmation()
        case .needsSetup: finish(.needsSetup)
        case .timeout: finish(.timeout)
        case .failure(let message): finish(.failure(message: message))
        }
    }

    private func awaitConfirmation() {
        if isEnabled() == target { return finish(.confirmed) }
        observer = notificationCenter.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isEnabled() == self.target else { return }
                self.finish(.confirmed)
            }
        }
        let nanos = UInt64(timeout * 1_000_000_000)
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled else { return }
            self?.finish(.timeout)
        }
    }

    private func finish(_ outcome: LowPowerToggleOutcome) {
        guard isPending else { return }
        if let observer { notificationCenter.removeObserver(observer) }
        observer = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        isPending = false
        let done = completion
        completion = nil
        done?(outcome)
    }
}
