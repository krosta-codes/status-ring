import Foundation

/// A raw `SFRemoteHotspotDevice` with its mapped form. The raw object is only handed back to the session.
struct HotspotDeviceEntry: @unchecked Sendable {
    let device: InstantHotspotDevice
    let raw: NSObject
}

typealias HotspotEnableCompletion = @convention(block) (AnyObject?, AnyObject?) -> Void

/// Receives `session:updatedFoundDevices:` on whatever thread the private framework uses.
/// Not actor-isolated on purpose: it maps the devices here and hops to main in `deliver`.
private final class HotspotSessionDelegate: NSObject {
    private let generation: Int
    private let deliver: @Sendable (Int, [HotspotDeviceEntry]) -> Void

    init(generation: Int, deliver: @escaping @Sendable (Int, [HotspotDeviceEntry]) -> Void) {
        self.generation = generation
        self.deliver = deliver
    }

    @objc(session:updatedFoundDevices:)
    func session(_ session: AnyObject?, updatedFoundDevices devices: AnyObject?) {
        let entries = InstantHotspotService.mapDevices(devices as? NSArray ?? [])
        deliver(generation, entries)
    }
}

/// Resumes its continuation exactly once, whichever of handler, stop and task cancellation comes first.
final class HotspotEnableAttempt: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<HotspotCredentials, Error>?
    private var early: Result<HotspotCredentials, Error>?
    private var finished = false

    func install(_ continuation: CheckedContinuation<HotspotCredentials, Error>) {
        lock.lock()
        if let early {
            self.early = nil
            lock.unlock()
            continuation.resume(with: early)
        } else {
            self.continuation = continuation
            lock.unlock()
        }
    }

    func finish(_ result: Result<HotspotCredentials, Error>) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        if let continuation {
            self.continuation = nil
            lock.unlock()
            continuation.resume(with: result)
        } else {
            early = result
            lock.unlock()
        }
    }
}

/// Keeps completion blocks alive until the framework called them.
private final class HotspotBlockKeeper: @unchecked Sendable {
    private let lock = NSLock()
    private var blocks: [Int: AnyObject] = [:]

    func add(_ key: Int, _ block: AnyObject) { lock.lock(); blocks[key] = block; lock.unlock() }
    func remove(_ key: Int) { lock.lock(); blocks[key] = nil; lock.unlock() }
}

@MainActor
final class InstantHotspotService: NSObject, InstantHotspotProviding {
    private static let setDelegateSelector = NSSelectorFromString("setDelegate:")
    private static let startSelector = NSSelectorFromString("startBrowsing")
    private static let stopSelector = NSSelectorFromString("stopBrowsing")
    private static let enableSelector = NSSelectorFromString("enableRemoteHotspotForDevice:withCompletionHandler:")

    private let sessionFactory: () -> NSObject?
    private var session: NSObject?
    private var delegate: HotspotSessionDelegate?
    private var generation = 0
    private var onDevices: (@MainActor ([InstantHotspotDevice]) -> Void)?
    private var rawDevices: [String: NSObject] = [:]
    private var waiting: [Int: HotspotEnableAttempt] = [:]
    private var nextAttemptKey = 0
    private let blocks = HotspotBlockKeeper()

    init(sessionFactory: @escaping () -> NSObject? = InstantHotspotService.makeSystemSession) {
        self.sessionFactory = sessionFactory
        super.init()
    }

    /// Loads the private framework at the first call, not at app launch.
    nonisolated static func makeSystemSession() -> NSObject? {
        guard dlopen("/System/Library/PrivateFrameworks/Sharing.framework/Sharing", RTLD_LAZY) != nil,
              let cls = NSClassFromString("SFRemoteHotspotSession") as? NSObject.Type else { return nil }
        return cls.init()
    }

    @discardableResult
    func start(onDevices: @escaping @MainActor ([InstantHotspotDevice]) -> Void) -> Bool {
        if session != nil {
            self.onDevices = onDevices
            return true
        }
        guard let candidate = sessionFactory() else { return false }
        for selector in [Self.setDelegateSelector, Self.startSelector, Self.stopSelector, Self.enableSelector]
        where !candidate.responds(to: selector) {
            return false
        }
        generation += 1
        let delegate = HotspotSessionDelegate(generation: generation) { [weak self] generation, entries in
            Task { @MainActor [weak self] in self?.receive(generation: generation, entries: entries) }
        }
        self.delegate = delegate
        session = candidate
        self.onDevices = onDevices
        _ = candidate.perform(Self.setDelegateSelector, with: delegate)
        _ = candidate.perform(Self.startSelector)
        return true
    }

    func stop() {
        let attempts = waiting
        waiting = [:]
        for attempt in attempts.values { attempt.finish(.failure(InstantHotspotError.cancelled)) }
        generation += 1
        if let session {
            _ = session.perform(Self.stopSelector)
            _ = session.perform(Self.setDelegateSelector, with: nil)
        }
        session = nil
        delegate = nil
        onDevices = nil
        rawDevices = [:]
    }

    func enable(deviceID: String) async throws -> HotspotCredentials {
        guard let session else { throw InstantHotspotError.unavailable }
        guard let raw = rawDevices[deviceID] else { throw InstantHotspotError.deviceGone }
        guard session.responds(to: Self.enableSelector) else { throw InstantHotspotError.unavailable }
        if Task.isCancelled { throw InstantHotspotError.cancelled }

        let attempt = HotspotEnableAttempt()
        nextAttemptKey += 1
        let key = nextAttemptKey
        waiting[key] = attempt
        defer { waiting[key] = nil }

        let block = Self.makeCompletion(attempt: attempt, keeper: blocks, key: key)
        let object = unsafeBitCast(block, to: AnyObject.self)
        blocks.add(key, object)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<HotspotCredentials, Error>) in
                attempt.install(continuation)
                _ = session.perform(Self.enableSelector, with: raw, with: object)
            }
        } onCancel: {
            attempt.finish(.failure(InstantHotspotError.cancelled))
        }
    }

    private func receive(generation: Int, entries: [HotspotDeviceEntry]) {
        guard generation == self.generation, session != nil else { return }
        var raws: [String: NSObject] = [:]
        for entry in entries { raws[entry.device.id] = entry.raw }
        rawDevices = raws
        onDevices?(entries.map(\.device))
    }

    // MARK: Off-main helpers

    /// Called by the framework off main. Reads name and password only here, never stores or logs them.
    nonisolated private static func makeCompletion(
        attempt: HotspotEnableAttempt, keeper: HotspotBlockKeeper, key: Int
    ) -> HotspotEnableCompletion {
        let block: HotspotEnableCompletion = { info, error in
            defer { keeper.remove(key) }
            guard error == nil, let info = info as? NSObject,
                  let name = readValue(info, "name") as? String, !name.isEmpty,
                  let password = readValue(info, "password") as? String, !password.isEmpty
            else {
                attempt.finish(.failure(InstantHotspotError.enableFailed))
                return
            }
            attempt.finish(.success(HotspotCredentials(ssid: name, password: password)))
        }
        return block
    }

    /// `value(forKey:)` raises an ObjC exception for an unknown key, so ask `responds(to:)` first.
    nonisolated private static func readValue(_ object: NSObject, _ key: String) -> Any? {
        guard object.responds(to: NSSelectorFromString(key)) else { return nil }
        return object.value(forKey: key)
    }

    nonisolated static func mapDevices(_ devices: NSArray) -> [HotspotDeviceEntry] {
        var seen = Set<String>()
        var result: [HotspotDeviceEntry] = []
        for case let raw as NSObject in devices {
            guard let name = readValue(raw, "deviceName") as? String, !name.isEmpty else { continue }
            let identifier = readValue(raw, "deviceIdentifier") as? String
            let id = identifier.flatMap { $0.isEmpty ? nil : $0 }
                ?? "object-\(UInt(bitPattern: ObjectIdentifier(raw).hashValue))"
            guard seen.insert(id).inserted else { continue }
            let battery = (readValue(raw, "batteryLife") as? NSNumber)?.intValue
            let bars = (readValue(raw, "signalStrength") as? NSNumber)?.intValue
            let type = (readValue(raw, "networkType") as? NSNumber)?.intValue ?? 0
            let device = InstantHotspotDevice(
                id: id,
                name: name,
                battery: battery.flatMap { (0...100).contains($0) ? $0 : nil },
                bars: bars.map { min(max($0, 0), 4) },
                networkType: type
            )
            result.append(HotspotDeviceEntry(device: device, raw: raw))
        }
        return result
    }
}
