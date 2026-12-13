# H-T1.1 Model (agent A)

Status: PASS (one open point, see below).

Files: DuoBar/Models/InstantHotspot.swift, DuoBarTests/InstantHotspotTests.swift. No other file edited (git diff of InstantHotspotTypes.swift is empty).

## Evidence
Final run `./run-tests.sh InstantHotspotTests`: 30 tests, 0 failures.

Red proofs (each change made, named tests failed, change undone, green again):
- map 8 to "LTE": testNetworkLabelTable
- enableAttempts default 1: testRetryAfterOneFailedEnable, testNoThirdEnableAttempt
- drop nearby filter: testPhoneWithHotspotOnIsNotListedTwice
- remove generation check after the enable phase: testResultOfAnOldJoinNeverChangesTheStateOfANewerJoin, testAbortCancelsARunningJoinAndStopsTheProvider
- provider stop at once: testStopDuringJoinReachesTheProviderOnlyAfterTheJoinEnded, testStopDuringJoinIsAlsoDeferredOverFailure, testStartDuringPendingStopCancelsTheStop
- remove customMirror (and its conformance) in InstantHotspotTypes.swift: testNoTextualFormOfTheCredentialsContainsThePassword (dump). Restored from backup.

## Public API
```swift
extension InstantHotspotDevice {
    var networkLabel: String?
    static func clampedBars(_ bars: Int?) -> Int?
    static func validBattery(_ battery: Int?) -> Int?
}
enum InstantHotspotState: Equatable { case idle, joining(deviceID: String), success(deviceID: String), failure(message: String) }

@MainActor final class InstantHotspotController: ObservableObject {
    @Published private(set) var devices: [InstantHotspotDevice]
    @Published private(set) var state: InstantHotspotState
    var onNetworkChanged: (() -> Void)?
    var isJoining: Bool { get }
    init(provider: any InstantHotspotProviding, joiner: any HotspotNetworkJoining,
         enableAttempts: Int = 2, enableLimit: TimeInterval = 35, joinLimit: TimeInterval = 25,
         sleep: @escaping @Sendable (TimeInterval) async throws -> Void = realSleep)
    func start(); func stop(); func abort()
    @discardableResult func join(deviceID: String) async -> Bool
    func networkStatusChanged(isOnHotspot: Bool)
    func clearTransientState()
}
struct HotspotRow: Identifiable, Equatable { let id: String; let name: String; let device: InstantHotspotDevice?; let network: NearbyWiFiNetwork?; let isCurrent: Bool }
enum HotspotSections {
    static func build(networks: [NearbyWiFiNetwork], devices: [InstantHotspotDevice], currentIsHotspot: Bool, currentSSID: String?) -> (hotspots: [HotspotRow], nearby: [NearbyWiFiNetwork])
}
```

## Behaviour choices and open points
- Message keys used: "Unable to Join", "Hotspot did not turn on", "Hotspot network not found". The two new ones are not yet in any strings file (task for another agent); localized() returns the key until then.
- A late joiner success after the failure was shown calls onNetworkChanged and also resets that failure to idle (same join generation only), because the error line would be wrong.
- abort() also clears devices and resumes the running join() with false; a still running associate that later succeeds calls onNetworkChanged.
- Enable errors other than unavailable/deviceGone/cancelled are retried (incl. enableFailed, timedOut, unknown); cancelled enable maps to "Unable to Join".
- Joined phone matching also requires the scan's current network SSID (if present) to equal currentSSID; names compared trimmed plus precomposed.
- OPEN: the generation guard after the join phase (second guard in join) has no deterministic red test: with abort the old join always resumes before a newer join can start. testResultOfAnOldJoinPhaseNeverChangesTheStateOfANewerJoin covers the behaviour but stays green without that guard. The guard after the enable phase is proven red.
- Swift String == is canonical equivalence, so the umlaut test checks utf8 bytes differ; the explicit precomposed compare is belt and braces.
- InstantHotspotTypes.swift has no clampedBars/validBattery of its own; the service agent may have its own copy, the lead unifies.
- run-tests.sh grep for "error:" misses compile errors of the form `file:line:col: error`; read build/xctest.log then.
