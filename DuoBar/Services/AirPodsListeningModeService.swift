import Combine
import CoreAudio
import Foundation

/// AirPods listening mode, as the macOS Sound menu offers it. Raw values are the `lstm` values.
enum ListeningMode: UInt32, CaseIterable, Equatable, Sendable {
    case off = 1
    case noiseCancellation = 2
    case transparency = 3
    case adaptive = 4

    /// Menu order of the macOS Sound menu.
    static let menuOrder: [ListeningMode] = [.off, .transparency, .adaptive, .noiseCancellation]

    /// `lsms` support mask: bit0 noise cancellation, bit1 transparency, bit2 adaptive. Off is always there.
    static func supported(mask: UInt32) -> [ListeningMode] {
        menuOrder.filter { mode in
            switch mode {
            case .off: return true
            case .noiseCancellation: return mask & 0x1 != 0
            case .transparency: return mask & 0x2 != 0
            case .adaptive: return mask & 0x4 != 0
            }
        }
    }

    var titleKey: String {
        switch self {
        case .off: return "Off"
        case .transparency: return "Transparency"
        case .adaptive: return "Adaptive"
        case .noiseCancellation: return "Noise Cancellation"
        }
    }

    var symbol: String {
        switch self {
        case .off: return "person.crop.circle"
        case .transparency: return "person.wave.2"
        case .adaptive: return "person.wave.2.fill"
        case .noiseCancellation: return "waveform.path.ecg"
        }
    }
}

/// Property access the service needs. The real one is CoreAudio; tests inject a fake.
protocol ListeningModeBackend: AnyObject {
    func defaultOutputDevice() -> UInt32
    func hasProperty(_ device: UInt32, _ selector: UInt32) -> Bool
    func read(_ device: UInt32, _ selector: UInt32) -> UInt32?
    func write(_ device: UInt32, _ selector: UInt32, _ value: UInt32) -> Bool
    /// Returns a token for `removeListener`, nil when registering failed. `handler` runs on main.
    func addListener(_ device: UInt32, _ selector: UInt32, _ handler: @escaping () -> Void) -> AnyObject?
    func addDefaultOutputListener(_ handler: @escaping () -> Void) -> AnyObject?
    func removeListener(_ token: AnyObject)
}

enum ListeningModeSelector {
    static let current: UInt32 = 0x6C73746D   // 'lstm'
    static let supportMask: UInt32 = 0x6C736D73 // 'lsms'
}

final class CoreAudioListeningModeBackend: ListeningModeBackend {
    private final class Token {
        var object: AudioObjectID
        var address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
        init(object: AudioObjectID, address: AudioObjectPropertyAddress, block: @escaping AudioObjectPropertyListenerBlock) {
            self.object = object
            self.address = address
            self.block = block
        }
    }

    func defaultOutputDevice() -> UInt32 { CAQuery.defaultOutput }

    func hasProperty(_ device: UInt32, _ selector: UInt32) -> Bool {
        guard device != AudioObjectID(kAudioObjectUnknown) else { return false }
        var addr = CAQuery.address(selector)
        return AudioObjectHasProperty(device, &addr)
    }

    func read(_ device: UInt32, _ selector: UInt32) -> UInt32? {
        CAQuery.value(device, selector, initial: UInt32(0))
    }

    func write(_ device: UInt32, _ selector: UInt32, _ value: UInt32) -> Bool {
        var addr = CAQuery.address(selector)
        var settable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(device, &addr, &settable) == noErr, settable.boolValue else { return false }
        var v = value
        return AudioObjectSetPropertyData(device, &addr, 0, nil, 4, &v) == noErr
    }

    func addListener(_ device: UInt32, _ selector: UInt32, _ handler: @escaping () -> Void) -> AnyObject? {
        add(device, CAQuery.address(selector), handler)
    }

    func addDefaultOutputListener(_ handler: @escaping () -> Void) -> AnyObject? {
        add(CAQuery.system, CAQuery.address(kAudioHardwarePropertyDefaultOutputDevice), handler)
    }

    private func add(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ handler: @escaping () -> Void) -> AnyObject? {
        let block: AudioObjectPropertyListenerBlock = { _, _ in handler() }
        var addr = address
        guard AudioObjectAddPropertyListenerBlock(object, &addr, .main, block) == noErr else { return nil }
        return Token(object: object, address: address, block: block)
    }

    func removeListener(_ token: AnyObject) {
        guard let token = token as? Token else { return }
        AudioObjectRemovePropertyListenerBlock(token.object, &token.address, .main, token.block)
    }
}

/// Reads and sets the listening mode of the current default output device when it supports it
/// (AirPods Pro / Max). Support = the `lsms` property exists and reads, not the device name.
/// Observation exists only between `start` and `stop` (panel visible, D9); no timers.
final class AirPodsListeningModeService: ObservableObject {
    @Published private(set) var supportedModes: [ListeningMode] = []
    @Published private(set) var currentMode: ListeningMode?

    private let backend: ListeningModeBackend
    private var device: UInt32 = 0
    private var modeToken: AnyObject?
    private var defaultToken: AnyObject?
    private(set) var isObserving = false

    init(backend: ListeningModeBackend = CoreAudioListeningModeBackend()) {
        self.backend = backend
    }

    deinit { stop() }

    var isSupported: Bool { !supportedModes.isEmpty }

    func start() {
        guard !isObserving else { return }
        isObserving = true
        defaultToken = backend.addDefaultOutputListener { [weak self] in self?.defaultOutputChanged() }
        attach()
    }

    func stop() {
        guard isObserving else { return }
        isObserving = false
        if let token = modeToken { backend.removeListener(token) }
        if let token = defaultToken { backend.removeListener(token) }
        modeToken = nil
        defaultToken = nil
    }

    /// Tap on a mode row: write `lstm`, then show what the device reports.
    @discardableResult
    func select(_ mode: ListeningMode) -> Bool {
        guard isSupported, supportedModes.contains(mode), device != 0 else { return false }
        let ok = backend.write(device, ListeningModeSelector.current, mode.rawValue)
        readCurrent()
        return ok && currentMode == mode
    }

    /// Re-reads support and mode without touching listeners.
    func refresh() {
        let id = backend.defaultOutputDevice()
        readSupport(for: id)
    }

    private func defaultOutputChanged() {
        guard isObserving else { return }
        attach()
    }

    /// Point the `lstm` listener at the current default output and read its state.
    private func attach() {
        if let token = modeToken { backend.removeListener(token) }
        modeToken = nil
        let id = backend.defaultOutputDevice()
        readSupport(for: id)
        if isSupported {
            modeToken = backend.addListener(id, ListeningModeSelector.current) { [weak self] in
                self?.readCurrent()
            }
        }
    }

    private func readSupport(for id: UInt32) {
        device = id
        guard id != 0,
              backend.hasProperty(id, ListeningModeSelector.supportMask),
              backend.hasProperty(id, ListeningModeSelector.current),
              let mask = backend.read(id, ListeningModeSelector.supportMask)
        else {
            supportedModes = []
            currentMode = nil
            return
        }
        let modes = ListeningMode.supported(mask: mask)
        if modes != supportedModes { supportedModes = modes }
        readCurrent()
    }

    private func readCurrent() {
        guard device != 0, let raw = backend.read(device, ListeningModeSelector.current) else {
            currentMode = nil
            return
        }
        let mode = ListeningMode(rawValue: raw)
        if mode != currentMode { currentMode = mode }
    }
}
