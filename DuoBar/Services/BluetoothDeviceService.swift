import Foundation
import IOBluetooth

struct BluetoothDeviceSummary: Equatable, Sendable, Identifiable {
    var address: String
    var name: String
    var isConnected: Bool
    /// Major device class "Audio/Video" (0x04).
    var isAudio: Bool

    var id: String { address }

    init(address: String, name: String, isConnected: Bool, isAudio: Bool = false) {
        self.address = address
        self.name = name
        self.isConnected = isConnected
        self.isAudio = isAudio
    }
}

enum BluetoothDeviceList {
    /// Dedupes by normalized address (a connected entry wins over a disconnected twin),
    /// then connected first, then by name (case-insensitive), then by address.
    static func arrange(_ devices: [BluetoothDeviceSummary]) -> [BluetoothDeviceSummary] {
        var byAddress: [String: BluetoothDeviceSummary] = [:]
        var order: [String] = []
        for device in devices {
            let key = normalize(device.address)
            guard !key.isEmpty else { continue }
            if let existing = byAddress[key] {
                if device.isConnected && !existing.isConnected { byAddress[key] = device }
            } else {
                byAddress[key] = device
                order.append(key)
            }
        }
        return order.compactMap { byAddress[$0] }.sorted { lhs, rhs in
            if lhs.isConnected != rhs.isConnected { return lhs.isConnected }
            let byName = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if byName != .orderedSame { return byName == .orderedAscending }
            return lhs.address < rhs.address
        }
    }

    static func normalize(_ address: String) -> String {
        address.lowercased().replacingOccurrences(of: ":", with: "-")
    }
}

/// Pure debounce decision: notifications fire several times per event and replay on
/// registration, so many requests inside one window collapse into one refresh.
struct BluetoothRefreshCoalescer {
    enum Action: Equatable {
        case schedule(after: TimeInterval)
        case ignore
    }

    let delay: TimeInterval
    private(set) var isPending = false

    init(delay: TimeInterval = 0.5) { self.delay = delay }

    mutating func request() -> Action {
        guard !isPending else { return .ignore }
        isPending = true
        return .schedule(after: delay)
    }

    /// Call when the scheduled refresh runs (or is cancelled).
    mutating func fired() { isPending = false }
}

/// Paired Bluetooth devices: list, connect, disconnect, and change observation.
///
/// THREADING
/// - `listDevices`, `connect`, `disconnect`: run on a private background queue; the completion
///   is delivered on the MAIN queue. `openConnection` blocks about 3 s, hence the queue.
///   The first IOBluetooth call can block on the TCC prompt, so never call IOBluetooth on main.
/// - `start`/`stop`: call from main. Observation exists ONLY between them (panel open to close).
///   `onChange` is called on main, debounced; the caller re-reads with `listDevices`.
/// - No timers except the one-shot debounce.
final class BluetoothDeviceService: NSObject, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.jurek.statusring.bluetooth-devices", qos: .userInitiated)
    private var coalescer = BluetoothRefreshCoalescer()
    private var onChange: (() -> Void)?
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
    private var generation = 0
    private(set) var isObserving = false

    func listDevices(completion: @escaping @MainActor ([BluetoothDeviceSummary]) -> Void) {
        queue.async {
            let devices = Self.readPairedDevices()
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(devices) } }
        }
    }

    func connect(address: String, completion: @escaping @MainActor (Bool) -> Void) {
        perform(address: address, completion: completion) { $0.openConnection() == kIOReturnSuccess }
    }

    func disconnect(address: String, completion: @escaping @MainActor (Bool) -> Void) {
        perform(address: address, completion: completion) { $0.closeConnection() == kIOReturnSuccess }
    }

    private func perform(
        address: String,
        completion: @escaping @MainActor (Bool) -> Void,
        action: @escaping (IOBluetoothDevice) -> Bool
    ) {
        queue.async {
            let device = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice])?.first {
                BluetoothDeviceList.normalize($0.addressString ?? "") == BluetoothDeviceList.normalize(address)
            }
            let ok = device.map(action) ?? false
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(ok) } }
        }
    }

    private static func readPairedDevices() -> [BluetoothDeviceSummary] {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        return BluetoothDeviceList.arrange(paired.compactMap { device in
            guard let address = device.addressString else { return nil }
            return BluetoothDeviceSummary(
                address: address,
                name: device.name ?? address,
                isConnected: device.isConnected(),
                isAudio: device.deviceClassMajor == 0x04
            )
        })
    }

    // MARK: Observation (panel open to close)

    func start(onChange: @escaping () -> Void) {
        guard !isObserving else { return }
        isObserving = true
        generation += 1
        let current = generation
        self.onChange = onChange
        coalescer = BluetoothRefreshCoalescer()
        // Warm up off main first: the first IOBluetooth call may wait for the TCC prompt.
        queue.async { [weak self] in
            _ = IOBluetoothDevice.pairedDevices()
            DispatchQueue.main.async {
                guard let self, self.isObserving, self.generation == current else { return }
                self.connectNotification = IOBluetoothDevice.register(
                    forConnectNotifications: self,
                    selector: #selector(self.deviceConnected(_:device:))
                )
                for case let device as IOBluetoothDevice in IOBluetoothDevice.pairedDevices() ?? []
                where device.isConnected() {
                    self.watchDisconnect(of: device)
                }
            }
        }
    }

    func stop() {
        guard isObserving else { return }
        isObserving = false
        generation += 1
        connectNotification?.unregister()
        connectNotification = nil
        disconnectNotifications.values.forEach { $0.unregister() }
        disconnectNotifications.removeAll()
        coalescer.fired()
        onChange = nil
    }

    private func watchDisconnect(of device: IOBluetoothDevice) {
        guard let address = device.addressString else { return }
        let key = BluetoothDeviceList.normalize(address)
        guard disconnectNotifications[key] == nil else { return }
        disconnectNotifications[key] = device.register(
            forDisconnectNotification: self,
            selector: #selector(deviceDisconnected(_:device:))
        )
    }

    @objc private func deviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        watchDisconnect(of: device)
        requestRefresh()
    }

    @objc private func deviceDisconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        if let address = device.addressString {
            let key = BluetoothDeviceList.normalize(address)
            disconnectNotifications.removeValue(forKey: key)?.unregister()
        }
        requestRefresh()
    }

    private func requestRefresh() {
        guard isObserving else { return }
        guard case .schedule(let delay) = coalescer.request() else { return }
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, qos: .utility, flags: []) { [weak self] in
            guard let self else { return }
            self.coalescer.fired()
            guard self.isObserving, self.generation == current else { return }
            self.onChange?()
        }
    }
}
