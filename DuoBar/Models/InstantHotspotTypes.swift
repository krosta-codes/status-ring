import Foundation

/// A phone of the same Apple Account that offers Instant Hotspot, also while its hotspot is off.
struct InstantHotspotDevice: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    /// Percent, nil when the phone sent no plausible value.
    let battery: Int?
    /// Signal bars 0...4, nil when unknown.
    let bars: Int?
    /// Raw `SFRemoteHotspotDevice.networkType`.
    let networkType: Int
}

/// Network name and password of an enabled hotspot. Every textual form hides the password.
struct HotspotCredentials: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let ssid: String
    let password: String

    var description: String { "HotspotCredentials(ssid: \(ssid), password: hidden)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: ["ssid": ssid], displayStyle: .struct) }
}

enum InstantHotspotError: Error, Equatable, Sendable {
    case unavailable
    case deviceGone
    case enableFailed
    case networkNotFound
    case joinFailed
    case timedOut
    case cancelled
}

/// Finds phones and turns their hotspot on. Browsing costs energy: only while the Wi-Fi panel is open.
@MainActor
protocol InstantHotspotProviding: AnyObject {
    /// Starts browsing. Returns false when the private API is missing; then `onDevices` is never called.
    /// A second call while browsing only replaces the handler.
    @discardableResult
    func start(onDevices: @escaping @MainActor ([InstantHotspotDevice]) -> Void) -> Bool
    /// Ends browsing. Also ends the XPC connection, so never call it while an enable is wanted;
    /// an enable still waiting then throws `cancelled`.
    func stop()
    /// One attempt to turn the hotspot on. Needs a running browse. No retry and no time limit here.
    func enable(deviceID: String) async throws -> HotspotCredentials
}

/// Joins the hotspot network once the phone has turned it on.
protocol HotspotNetworkJoining: Sendable {
    /// Scans for `ssid` (with its own retry) and associates. Cancelling the calling task stops it before
    /// the next scan and before `associate`; a running `associate` cannot be stopped.
    /// Returns normally only when `associate` succeeded, also when that was after a cancel.
    func join(ssid: String, password: String) async throws
}
