import Combine
import Foundation

// MARK: - Sanitizing and labels

extension InstantHotspotDevice {
    /// Cellular type shown next to the signal bars. Fixed table, anything else has no label.
    var networkLabel: String? {
        switch networkType {
        case 1: "1x"
        case 2: "GPRS"
        case 3: "EDGE"
        case 4: "3G"
        case 5: "HSDPA"
        case 6: "4G"
        case 7: "LTE"
        case 8: "5G"
        default: nil
        }
    }

    /// Signal bars clamped to 0...4, unknown stays unknown.
    static func clampedBars(_ bars: Int?) -> Int? {
        guard let bars else { return nil }
        return min(max(bars, 0), 4)
    }

    /// Battery percent, a value outside 0...100 is not plausible and dropped.
    static func validBattery(_ battery: Int?) -> Int? {
        guard let battery, (0...100).contains(battery) else { return nil }
        return battery
    }
}

// MARK: - Controller

enum InstantHotspotState: Equatable {
    case idle
    case joining(deviceID: String)
    case success(deviceID: String)
    case failure(message: String)
}

/// Lists phones with Instant Hotspot and runs one join: enable the hotspot (with one retry),
/// then join its network. The password only lives in local variables of `join`.
@MainActor
final class InstantHotspotController: ObservableObject {
    @Published private(set) var devices: [InstantHotspotDevice] = []
    @Published private(set) var state: InstantHotspotState = .idle

    /// Called after `associate` succeeded, also when that happened late, after a failure was shown.
    var onNetworkChanged: (() -> Void)?

    private let provider: any InstantHotspotProviding
    private let joiner: any HotspotNetworkJoining
    private let enableAttempts: Int
    private let enableLimit: TimeInterval
    private let joinLimit: TimeInterval
    private let sleep: @Sendable (TimeInterval) async throws -> Void

    private var generation: UInt = 0
    private var isBrowsing = false
    private var stopIsPending = false
    private var cancelActiveJoin: (() -> Void)?

    init(
        provider: any InstantHotspotProviding,
        joiner: any HotspotNetworkJoining,
        enableAttempts: Int = 2,
        enableLimit: TimeInterval = 35,
        joinLimit: TimeInterval = 25,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = InstantHotspotController.realSleep
    ) {
        self.provider = provider
        self.joiner = joiner
        self.enableAttempts = enableAttempts
        self.enableLimit = enableLimit
        self.joinLimit = joinLimit
        self.sleep = sleep
    }

    var isJoining: Bool {
        if case .joining = state { return true }
        return false
    }

    // MARK: Browsing

    func start() {
        stopIsPending = false
        isBrowsing = true
        let started = provider.start { [weak self] found in
            self?.receive(found)
        }
        if !started { devices = [] }
    }

    func stop() {
        isBrowsing = false
        devices = []
        if isJoining {
            stopIsPending = true
        } else {
            stopIsPending = false
            provider.stop()
        }
    }

    /// Wi-Fi was switched off: nothing can join any more.
    func abort() {
        generation &+= 1
        cancelActiveJoin?()
        cancelActiveJoin = nil
        state = .idle
        stopIsPending = false
        isBrowsing = false
        devices = []
        provider.stop()
    }

    private func receive(_ found: [InstantHotspotDevice]) {
        guard isBrowsing else { return }
        if found != devices { devices = found }
    }

    // MARK: State

    /// The Wi-Fi status changed: once the Mac is on the hotspot the success mark has done its job.
    func networkStatusChanged(isOnHotspot: Bool) {
        guard isOnHotspot, case .success = state else { return }
        state = .idle
    }

    func clearTransientState() {
        switch state {
        case .success, .failure: state = .idle
        case .idle, .joining: break
        }
    }

    // MARK: Join

    @discardableResult
    func join(deviceID: String) async -> Bool {
        guard !isJoining, devices.contains(where: { $0.id == deviceID }) else { return false }

        generation &+= 1
        let generation = generation
        state = .joining(deviceID: deviceID)

        // Enable phase: retry only after an error, the whole phase has one time limit.
        let provider = provider
        let attempts = max(1, enableAttempts)
        let enableOutcome = await race(
            limit: enableLimit,
            operation: { try await Self.enableWithRetry(provider: provider, deviceID: deviceID, attempts: attempts) },
            late: { _ in }
        )
        guard generation == self.generation else { return false }

        let credentials: HotspotCredentials
        switch enableOutcome {
        case .timedOut:
            return fail(Self.enableFailureMessage)
        case .completed(.failure(let error)):
            return fail(Self.enableMessage(for: error))
        case .completed(.success(let value)):
            credentials = value
        }

        // Join phase: the joiner runs in its own task. On the time limit that task is cancelled
        // and not awaited, a running associate cannot be stopped.
        let joiner = joiner
        let ssid = credentials.ssid
        let password = credentials.password
        let joinOutcome = await race(
            limit: joinLimit,
            operation: { try await joiner.join(ssid: ssid, password: password) },
            late: { [weak self] result in
                if case .success = result { self?.joinSucceededLate(generation: generation) }
            }
        )
        guard generation == self.generation else {
            // Aborted or replaced meanwhile: the state belongs to someone else, but the network changed.
            if case .completed(.success) = joinOutcome { onNetworkChanged?() }
            return false
        }

        switch joinOutcome {
        case .timedOut:
            return fail(Self.notFoundMessage)
        case .completed(.failure(let error)):
            return fail(Self.joinMessage(for: error))
        case .completed(.success):
            state = .success(deviceID: deviceID)
            finishJoin()
            onNetworkChanged?()
            return true
        }
    }

    private func fail(_ message: String) -> Bool {
        state = .failure(message: message)
        finishJoin()
        return false
    }

    private func finishJoin() {
        guard stopIsPending else { return }
        stopIsPending = false
        provider.stop()
    }

    private func joinSucceededLate(generation lateGeneration: UInt) {
        // The earlier failure line is wrong now: the Mac is on the hotspot.
        if lateGeneration == generation, case .failure = state { state = .idle }
        onNetworkChanged?()
    }

    private static func enableWithRetry(
        provider: any InstantHotspotProviding,
        deviceID: String,
        attempts: Int
    ) async throws -> HotspotCredentials {
        var attempt = 0
        while true {
            attempt += 1
            try Task.checkCancellation()
            do {
                return try await provider.enable(deviceID: deviceID)
            } catch is CancellationError {
                throw InstantHotspotError.cancelled
            } catch let error as InstantHotspotError {
                switch error {
                case .unavailable, .deviceGone, .cancelled: throw error
                default: break
                }
                if attempt >= attempts || Task.isCancelled { throw error }
            } catch {
                if attempt >= attempts || Task.isCancelled { throw error }
            }
        }
    }

    // MARK: Time limit without waiting for the work

    private enum RaceOutcome<T: Sendable>: Sendable {
        case completed(Result<T, Error>)
        case timedOut
    }

    /// Resolves exactly once: with the operation's result, the time limit or an abort.
    private final class RaceBox<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<RaceOutcome<T>, Never>?
        private var outcome: RaceOutcome<T>?

        func install(_ continuation: CheckedContinuation<RaceOutcome<T>, Never>) {
            lock.lock()
            if let outcome {
                lock.unlock()
                continuation.resume(returning: outcome)
            } else {
                self.continuation = continuation
                lock.unlock()
            }
        }

        /// False when it was resolved before.
        @discardableResult
        func resolve(_ value: RaceOutcome<T>) -> Bool {
            lock.lock()
            guard outcome == nil else {
                lock.unlock()
                return false
            }
            outcome = value
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(returning: value)
            return true
        }
    }

    /// Unstructured tasks on purpose: a task group would wait for the operation, and a running
    /// CoreWLAN associate blocks and cannot be cancelled. `late` gets the result of an operation
    /// that ended after the race was already decided.
    private func race<T: Sendable>(
        limit: TimeInterval,
        operation: @escaping @MainActor @Sendable () async throws -> T,
        late: @escaping @MainActor @Sendable (Result<T, Error>) -> Void
    ) async -> RaceOutcome<T> {
        let box = RaceBox<T>()
        let sleep = sleep
        let work = Task { @MainActor in
            let result: Result<T, Error>
            do { result = .success(try await operation()) } catch { result = .failure(error) }
            if !box.resolve(.completed(result)) { late(result) }
        }
        let timer = Task {
            do {
                try await sleep(limit)
                box.resolve(.timedOut)
            } catch {}
        }
        cancelActiveJoin = {
            box.resolve(.completed(.failure(InstantHotspotError.cancelled)))
            work.cancel()
            timer.cancel()
        }
        let outcome = await withCheckedContinuation { box.install($0) }
        timer.cancel()
        if case .completed = outcome {} else { work.cancel() }
        cancelActiveJoin = nil
        return outcome
    }

    @Sendable nonisolated private static func realSleep(_ seconds: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }

    // MARK: Messages

    private static var enableFailureMessage: String { localized("Hotspot did not turn on") }
    private static var notFoundMessage: String { localized("Hotspot network not found") }

    private static func enableMessage(for error: Error) -> String {
        if let error = error as? InstantHotspotError, error == .cancelled { return localized("Unable to Join") }
        return enableFailureMessage
    }

    private static func joinMessage(for error: Error) -> String {
        if let error = error as? InstantHotspotError, error == .networkNotFound { return notFoundMessage }
        return localized("Unable to Join")
    }
}

// MARK: - Sections

struct HotspotRow: Identifiable, Equatable {
    let id: String
    let name: String
    let device: InstantHotspotDevice?
    let network: NearbyWiFiNetwork?
    let isCurrent: Bool
}

/// Builds the "Personal Hotspot" rows and the remaining nearby list.
enum HotspotSections {
    static func build(
        networks: [NearbyWiFiNetwork],
        devices: [InstantHotspotDevice],
        currentIsHotspot: Bool,
        currentSSID: String?
    ) -> (hotspots: [HotspotRow], nearby: [NearbyWiFiNetwork]) {
        let split = NearbyWiFiSections.split(networks, currentIsHotspot: currentIsHotspot)
        let deviceNames = Set(devices.map { key($0.name) })
        let nearby = split.nearby.filter { !deviceNames.contains(key($0.ssid)) }

        var matchedDevice: InstantHotspotDevice?
        if currentIsHotspot, let currentSSID = SSIDValue.normalized(currentSSID) {
            let wanted = key(currentSSID)
            let networkFits = split.hotspot.map { key($0.ssid) == wanted } ?? true
            if networkFits {
                matchedDevice = devices.first { key($0.name) == wanted }
            }
        }

        var rows: [HotspotRow] = []
        if let matchedDevice {
            rows.append(HotspotRow(
                id: matchedDevice.id,
                name: matchedDevice.name,
                device: matchedDevice,
                network: split.hotspot,
                isCurrent: true
            ))
        } else if let current = split.hotspot {
            rows.append(HotspotRow(id: current.id, name: current.ssid, device: nil, network: current, isCurrent: true))
        }
        for device in devices where device.id != matchedDevice?.id {
            rows.append(HotspotRow(id: device.id, name: device.name, device: device, network: nil, isCurrent: false))
        }
        return (rows, nearby)
    }

    private static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
    }
}
