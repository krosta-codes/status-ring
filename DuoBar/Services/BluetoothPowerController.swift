import Foundation

/// Bluetooth controller power, read and write.
///
/// THREADING: every call into IOBluetooth runs OFF the main thread. The first call of a
/// process can block inside IOBluetooth until the user answers the Bluetooth TCC prompt
/// (kTCCServiceBluetoothAlways); on the main thread that would freeze the popover.
protocol BluetoothPowerControlling: AnyObject {
    /// nil when the symbol is missing or the controller cannot be read.
    func currentPowerState() -> Bool?
    /// Returns false when the request could not even be issued (symbol missing or call failed).
    func setPower(_ enabled: Bool) -> Bool
}

/// Resolves the private `IOBluetoothPreferenceGet/SetControllerPowerState` via dlsym
/// (the approach blueutil uses). Nil-safe: a missing symbol yields nil / false.
final class IOBluetoothPreferencePowerController: BluetoothPowerControlling {
    private typealias GetFunction = @convention(c) () -> Int32
    private typealias SetFunction = @convention(c) (Int32) -> Int32

    private let getFunction: GetFunction?
    private let setFunction: SetFunction?

    init() {
        let handle = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_NOW)
        if let handle, let get = dlsym(handle, "IOBluetoothPreferenceGetControllerPowerState") {
            getFunction = unsafeBitCast(get, to: GetFunction.self)
        } else {
            getFunction = nil
        }
        if let handle, let set = dlsym(handle, "IOBluetoothPreferenceSetControllerPowerState") {
            setFunction = unsafeBitCast(set, to: SetFunction.self)
        } else {
            setFunction = nil
        }
    }

    var isSupported: Bool { getFunction != nil && setFunction != nil }

    func currentPowerState() -> Bool? {
        guard let getFunction else { return nil }
        return getFunction() != 0
    }

    func setPower(_ enabled: Bool) -> Bool {
        guard let setFunction else { return false }
        return setFunction(enabled ? 1 : 0) == 0
    }
}

enum BluetoothPowerControlResult: Equatable {
    case success(actualPowerState: Bool)
    case unavailable
    case failure(actualPowerState: Bool?, message: String)
}

/// Sets power, then reads back with a short bounded wait (spike: read-back true after about 1 s).
/// Blocks the calling thread up to `timeout`: call it off main.
struct BluetoothPowerControlCoordinator {
    let controller: BluetoothPowerControlling
    var timeout: TimeInterval = 3
    var pollInterval: TimeInterval = 0.2
    /// Injected so tests do not sleep.
    var sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }

    static let stateDidNotUpdateMessage = "Bluetooth power state did not update"
    static let requestRejectedMessage = "Bluetooth power request was rejected"

    func setPower(_ enabled: Bool) -> BluetoothPowerControlResult {
        guard controller.currentPowerState() != nil else { return .unavailable }
        guard controller.setPower(enabled) else {
            return .failure(
                actualPowerState: controller.currentPowerState(),
                message: Self.requestRejectedMessage
            )
        }

        var waited: TimeInterval = 0
        var actual = controller.currentPowerState()
        while actual != enabled, waited < timeout {
            sleep(pollInterval)
            waited += pollInterval
            actual = controller.currentPowerState()
        }

        guard let actual else { return .unavailable }
        guard actual == enabled else {
            return .failure(actualPowerState: actual, message: Self.stateDidNotUpdateMessage)
        }
        return .success(actualPowerState: actual)
    }
}
