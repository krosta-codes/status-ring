import XCTest
@testable import DuoBar

final class NearbyWiFiTests: XCTestCase {
    func testJoinedHotspotMovesToItsOwnSection() {
        let networks = NearbyWiFiListBuilder.makeNetworks(from: [
            candidate(id: "phone", ssid: "J Dog", rssi: -45, security: .personal, isCurrent: true),
            candidate(id: "home", ssid: "Home", rssi: -60, security: .personal)
        ])

        let hotspot = NearbyWiFiSections.split(networks, currentIsHotspot: true)
        XCTAssertEqual(hotspot.hotspot?.id, "phone")
        XCTAssertEqual(hotspot.nearby.map(\.id), ["home"])

        let regular = NearbyWiFiSections.split(networks, currentIsHotspot: false)
        XCTAssertNil(regular.hotspot)
        XCTAssertEqual(regular.nearby.map(\.id), ["phone", "home"])
    }

    func testHotspotWithoutCurrentScanRowKeepsList() {
        let networks = NearbyWiFiListBuilder.makeNetworks(from: [
            candidate(id: "home", ssid: "Home", rssi: -60)
        ])
        let split = NearbyWiFiSections.split(networks, currentIsHotspot: true)
        XCTAssertNil(split.hotspot)
        XCTAssertEqual(split.nearby.map(\.id), ["home"])
    }

    func testDeduplicatesSameVisibleIdentityAndKeepsStrongestCandidate() {
        let networks = NearbyWiFiListBuilder.makeNetworks(from: [
            candidate(id: "weak", ssid: "Home", rssi: -79, security: .personal),
            candidate(id: "strong", ssid: "Home", rssi: -48, security: .personal),
            candidate(id: "open", ssid: "Home", rssi: -60, security: .open)
        ])

        XCTAssertEqual(networks.map(\.id), ["strong", "open"])
    }

    func testCurrentNetworkIsFirstEvenWhenAnotherNetworkIsStronger() {
        let networks = NearbyWiFiListBuilder.makeNetworks(from: [
            candidate(id: "strong", ssid: "Cafe", rssi: -35, security: .open),
            candidate(id: "current", ssid: "Home", rssi: -74, security: .personal, isCurrent: true)
        ])

        XCTAssertEqual(networks.map(\.id), ["current", "strong"])
    }

    func testSortingIsSignalFirstThenDeterministicByName() {
        let networks = NearbyWiFiListBuilder.makeNetworks(from: [
            candidate(id: "z", ssid: "Zulu", rssi: -60),
            candidate(id: "a", ssid: "Alpha", rssi: -60),
            candidate(id: "m", ssid: "Medium", rssi: -70)
        ])

        XCTAssertEqual(networks.map(\.id), ["a", "z", "m"])
    }

    func testBlankSSIDValuesAreExcluded() {
        let networks = NearbyWiFiListBuilder.makeNetworks(from: [
            candidate(id: "blank", ssid: "  \n", rssi: -40),
            candidate(id: "valid", ssid: " Home ", rssi: -50)
        ])

        XCTAssertEqual(networks.map(\.ssid), ["Home"])
    }

    func testSignalThresholdsMatchProductionNetworkStatus() {
        XCTAssertEqual(network(id: "strong", rssi: -67).signalLevel, .strong)
        XCTAssertEqual(network(id: "medium-high", rssi: -68).signalLevel, .medium)
        XCTAssertEqual(network(id: "medium-low", rssi: -75).signalLevel, .medium)
        XCTAssertEqual(network(id: "weak", rssi: -76).signalLevel, .weak)
    }

    @MainActor
    func testWiFiOffClearsResultsWithoutReportingScanFailure() async {
        let provider = TestNearbyWiFiProvider(
            scanResult: NearbyWiFiScanResult(isWiFiPoweredOn: false, networks: [])
        )
        let controller = NearbyWiFiController(provider: provider)

        await controller.refresh()

        XCTAssertEqual(controller.isWiFiPoweredOn, false)
        XCTAssertEqual(controller.networks, [])
        XCTAssertEqual(controller.state, .idle)
    }

    @MainActor
    func testControllerDoesNotScanUntilExplicitlyRequested() async {
        let provider = TestNearbyWiFiProvider()
        _ = NearbyWiFiController(provider: provider)

        let scanCallCount = await provider.scanCallCount
        XCTAssertEqual(scanCallCount, 0)
    }

    @MainActor
    func testScanFailureUsesConciseState() async {
        let provider = TestNearbyWiFiProvider(scanError: TestError.failed)
        let controller = NearbyWiFiController(provider: provider)

        await controller.refresh()

        XCTAssertEqual(controller.state, .failure(message: localized("Unable to Scan")))
    }

    @MainActor
    func testFreshNonemptyCachePreventsRepeatedAutomaticScan() async {
        var now = Date(timeIntervalSince1970: 100)
        let provider = TestNearbyWiFiProvider(
            scanResult: NearbyWiFiScanResult(
                isWiFiPoweredOn: true,
                networks: [candidate(id: "home", ssid: "Home", rssi: -50)]
            )
        )
        let controller = NearbyWiFiController(provider: provider, cacheDuration: 15, now: { now })

        await controller.scanIfNeeded()
        now.addTimeInterval(5)
        await controller.scanIfNeeded()

        let scanCallCount = await provider.scanCallCount
        XCTAssertEqual(scanCallCount, 1)
    }

    @MainActor
    func testOverlappingScanIsPrevented() async {
        let provider = TestNearbyWiFiProvider(suspendScan: true)
        let controller = NearbyWiFiController(provider: provider)
        let first = Task { await controller.refresh() }
        await provider.waitUntilScanStarted()

        await controller.refresh()
        let scanCallCount = await provider.scanCallCount
        XCTAssertEqual(scanCallCount, 1)

        await provider.resumeScan()
        await first.value
    }

    @MainActor
    func testStaleScanCompletionIsRejected() async {
        let provider = TestNearbyWiFiProvider(
            scanResult: NearbyWiFiScanResult(
                isWiFiPoweredOn: true,
                networks: [candidate(id: "late", ssid: "Late", rssi: -40)]
            ),
            suspendScan: true
        )
        let controller = NearbyWiFiController(provider: provider)
        let request = Task { await controller.refresh() }
        await provider.waitUntilScanStarted()

        controller.invalidatePendingRequests()
        await provider.resumeScan()
        await request.value

        XCTAssertEqual(controller.networks, [])
        XCTAssertEqual(controller.state, .idle)
    }

    @MainActor
    func testAuthorizationRefreshIsCoalescedUntilCurrentScanFinishes() async {
        let provider = TestNearbyWiFiProvider(suspendScan: true)
        let controller = NearbyWiFiController(provider: provider)
        let first = Task { await controller.refresh() }
        await provider.waitUntilScanStarted()

        controller.refreshAfterCurrentRequest()
        controller.refreshAfterCurrentRequest()
        await provider.resumeScan()
        await first.value

        let scanCallCount = await provider.scanCallCount
        XCTAssertEqual(scanCallCount, 2)
    }

    @MainActor
    func testJoinCannotStartWhileScanIsActive() async {
        let provider = TestNearbyWiFiProvider(suspendScan: true)
        let controller = NearbyWiFiController(provider: provider)
        let scan = Task { await controller.refresh() }
        await provider.waitUntilScanStarted()

        let joined = await controller.join(network(id: "open"), password: nil)
        let associationCallCount = await provider.associationCallCount
        XCTAssertFalse(joined)
        XCTAssertEqual(associationCallCount, 0)

        await provider.resumeScan()
        await scan.value
    }

    @MainActor
    func testSuccessfulJoinAndDuplicateJoinPrevention() async {
        let provider = TestNearbyWiFiProvider(suspendAssociation: true)
        let controller = NearbyWiFiController(provider: provider)
        let selected = network(id: "home", security: .personal)
        let first = Task { await controller.join(selected, password: "secret") }
        await provider.waitUntilAssociationStarted()

        let duplicate = await controller.join(selected, password: "secret")
        XCTAssertFalse(duplicate)
        let associationCallCount = await provider.associationCallCount
        XCTAssertEqual(associationCallCount, 1)

        await provider.resumeAssociation()
        let joined = await first.value
        XCTAssertTrue(joined)
        XCTAssertEqual(controller.state, .success(networkID: "home"))
        let password = await provider.lastPassword
        XCTAssertEqual(password, "secret")
    }

    // MARK: Saved passwords

    @MainActor
    func testPasswordIsSavedOnlyAfterASuccessfulJoinAndThenUsed() async {
        let store = FakePasswordStore()
        let home = network(id: "home", security: .personal)
        let failing = NearbyWiFiController(
            provider: TestNearbyWiFiProvider(associationError: TestError.failed), passwordStore: store)
        _ = await failing.join(home, password: "typo")
        XCTAssertTrue(store.saved.isEmpty)

        let provider = TestNearbyWiFiProvider()
        let controller = NearbyWiFiController(provider: provider, passwordStore: store)
        let first = await controller.joinWithSavedPassword(home)
        XCTAssertEqual(first, .needsPassword)
        XCTAssertEqual(controller.state, .idle)
        let joined = await controller.join(home, password: "secret")
        XCTAssertTrue(joined)
        XCTAssertEqual(store.saved, [home.ssid: "secret"])

        let second = await controller.joinWithSavedPassword(home)
        XCTAssertEqual(second, .joined)
        let used = await provider.lastPassword
        let calls = await provider.associationCallCount
        XCTAssertEqual(used, "secret")
        XCTAssertEqual(calls, 2)
    }

    @MainActor
    func testRejectedSavedPasswordIsForgottenAndAskedAgain() async {
        let home = network(id: "home", security: .personal)
        for (error, isForgotten) in [
            (NSError(domain: "com.apple.coreWLAN.error", code: -3912), true),
            (NSError(domain: "com.apple.coreWLAN.error", code: -3924), true),
            (NSError(domain: "com.apple.coreWLAN.error", code: -3925), false),
            (NSError(domain: "com.apple.coreWLAN.error", code: -3905), false),
            (NSError(domain: "other", code: -3924), false)
        ] {
            let store = FakePasswordStore([home.ssid: "old"])
            let controller = NearbyWiFiController(
                provider: TestNearbyWiFiProvider(associationError: error), passwordStore: store)
            let result = await controller.joinWithSavedPassword(home)
            XCTAssertEqual(result, .needsPassword)
            // A rejected saved password is named: the app has just given up on it.
            XCTAssertEqual(controller.state, .failure(message: localized(isForgotten ? "Saved password did not work" : "Unable to Join")))
            XCTAssertEqual(store.saved.isEmpty, isForgotten, "\(error.domain) \(error.code)")
        }
    }

    @MainActor
    func testSecondClickDuringASavedPasswordJoinIsRefused() async {
        let provider = TestNearbyWiFiProvider(suspendAssociation: true)
        let home = network(id: "home", security: .personal)
        let controller = NearbyWiFiController(provider: provider, passwordStore: FakePasswordStore([home.ssid: "secret"]))
        let first = Task { await controller.joinWithSavedPassword(home) }
        await provider.waitUntilAssociationStarted()
        let second = await controller.joinWithSavedPassword(home)
        XCTAssertEqual(second, .refused)
        await provider.resumeAssociation()
        let result = await first.value
        XCTAssertEqual(result, .joined)
    }

    @MainActor
    func testWithoutAStoreEveryJoinAsksAndOpenNetworksSaveNothing() async {
        let home = network(id: "home", security: .personal)
        let controller = NearbyWiFiController(provider: TestNearbyWiFiProvider())
        let result = await controller.joinWithSavedPassword(home)
        XCTAssertEqual(result, .needsPassword)

        let store = FakePasswordStore()
        let open = NearbyWiFiController(provider: TestNearbyWiFiProvider(), passwordStore: store)
        _ = await open.join(network(id: "open", security: .open), password: "must-not-save")
        XCTAssertTrue(store.saved.isEmpty)
    }

    // MARK: Passwords of macOS

    @MainActor
    func testPasswordOfMacOSIsUsedOnceAndSavedAfterTheJoin() async {
        let home = network(id: "home", security: .personal)
        let store = FakePasswordStore()
        let system = FakeSystemPasswords(known: [home.ssid], password: "from-macos")
        let provider = TestNearbyWiFiProvider()
        let controller = NearbyWiFiController(provider: provider, passwordStore: store, systemPasswords: system)

        let first = await controller.joinWithSavedPassword(home)
        let second = await controller.joinWithSavedPassword(home)
        XCTAssertEqual([first, second], [.joined, .joined])
        XCTAssertEqual(store.saved, [home.ssid: "from-macos"])
        XCTAssertEqual(system.reads, 1)
        let used = await provider.lastPassword
        XCTAssertEqual(used, "from-macos")
    }

    @MainActor
    func testDecliningTheMacOSWindowAsksForThePasswordAndNeverLoops() async {
        let home = network(id: "home", security: .personal)
        let system = FakeSystemPasswords(known: [home.ssid], password: nil)
        let provider = TestNearbyWiFiProvider()
        let controller = NearbyWiFiController(
            provider: provider, passwordStore: FakePasswordStore(), systemPasswords: system)

        for _ in 0..<3 {
            let result = await controller.joinWithSavedPassword(home)
            XCTAssertEqual(result, .needsPassword)
            XCTAssertEqual(controller.state, .idle)
        }
        XCTAssertEqual(system.reads, 1)
        let calls = await provider.associationCallCount
        XCTAssertEqual(calls, 0)
    }

    @MainActor
    func testFailedJoinWithThePasswordOfMacOSSavesNothingAndDoesNotAskAgain() async {
        let home = network(id: "home", security: .personal)
        let store = FakePasswordStore()
        let system = FakeSystemPasswords(known: [home.ssid], password: "outdated")
        let controller = NearbyWiFiController(
            provider: TestNearbyWiFiProvider(associationError: TestError.failed), passwordStore: store, systemPasswords: system)
        for _ in 0..<2 {
            let result = await controller.joinWithSavedPassword(home)
            XCTAssertEqual(result, .needsPassword)
        }
        XCTAssertTrue(store.saved.isEmpty)
        XCTAssertEqual(system.reads, 1)
    }

    @MainActor
    func testMacOSIsNotAskedForUnknownNetworksOrWithoutAStore() async {
        let home = network(id: "home", security: .personal)
        let unknown = FakeSystemPasswords(known: [], password: "x")
        let first = NearbyWiFiController(
            provider: TestNearbyWiFiProvider(), passwordStore: FakePasswordStore(), systemPasswords: unknown)
        _ = await first.joinWithSavedPassword(home)
        XCTAssertEqual(unknown.reads, 0)

        let known = FakeSystemPasswords(known: [home.ssid], password: "x")
        let second = NearbyWiFiController(provider: TestNearbyWiFiProvider(), systemPasswords: known)
        let result = await second.joinWithSavedPassword(home)
        XCTAssertEqual(result, .needsPassword)
        XCTAssertEqual(known.reads, 0)
    }

    @MainActor
    func testFailedJoinUsesConciseState() async {
        let provider = TestNearbyWiFiProvider(associationError: TestError.failed)
        let controller = NearbyWiFiController(provider: provider)

        let joined = await controller.join(network(id: "home", security: .personal), password: "wrong")

        XCTAssertFalse(joined)
        XCTAssertEqual(controller.state, .failure(message: localized("Unable to Join")))
    }

    @MainActor
    func testStaleJoinCompletionCannotClaimSuccess() async {
        let provider = TestNearbyWiFiProvider(suspendAssociation: true)
        let controller = NearbyWiFiController(provider: provider)
        let request = Task { await controller.join(network(id: "home"), password: nil) }
        await provider.waitUntilAssociationStarted()

        controller.invalidatePendingRequests()
        await provider.resumeAssociation()

        let joined = await request.value
        XCTAssertFalse(joined)
        XCTAssertEqual(controller.state, .idle)
    }

    @MainActor
    func testCurrentNetworkSelectionDoesNothing() async {
        let provider = TestNearbyWiFiProvider()
        let controller = NearbyWiFiController(provider: provider)

        let result = await controller.join(network(id: "current", isCurrent: true), password: nil)

        XCTAssertTrue(result)
        let associationCallCount = await provider.associationCallCount
        XCTAssertEqual(associationCallCount, 0)
    }

    @MainActor
    func testUnsupportedAssociationFallsBackWithoutCallingProvider() async {
        let provider = TestNearbyWiFiProvider()
        let controller = NearbyWiFiController(provider: provider)

        let result = await controller.join(network(id: "enterprise", security: .enterprise), password: nil)

        XCTAssertFalse(result)
        let associationCallCount = await provider.associationCallCount
        XCTAssertEqual(associationCallCount, 0)
    }

    @MainActor
    func testOpenNetworkNeverSuppliesPassword() async {
        let provider = TestNearbyWiFiProvider()
        let controller = NearbyWiFiController(provider: provider)

        let joined = await controller.join(network(id: "open", security: .open), password: "must-not-pass")
        let password = await provider.lastPassword
        XCTAssertTrue(joined)
        XCTAssertNil(password)
    }

    @MainActor
    func testPasswordNeverAppearsInControllerStateOrNetworkModel() async {
        let provider = TestNearbyWiFiProvider()
        let controller = NearbyWiFiController(provider: provider)
        let secret = "do-not-persist-this"

        _ = await controller.join(network(id: "secured", security: .personal), password: secret)

        XCTAssertFalse(String(describing: controller.state).contains(secret))
        XCTAssertFalse(String(describing: controller.networks).contains(secret))
    }

    private func candidate(
        id: String,
        ssid: String,
        rssi: Int,
        security: NearbyWiFiSecurity = .personal,
        isCurrent: Bool = false
    ) -> NearbyWiFiScanCandidate {
        NearbyWiFiScanCandidate(
            id: id,
            ssid: ssid,
            bssid: nil,
            rssi: rssi,
            channelNumber: nil,
            security: security,
            isCurrent: isCurrent
        )
    }

    private func network(
        id: String,
        rssi: Int = -50,
        security: NearbyWiFiSecurity = .open,
        isCurrent: Bool = false
    ) -> NearbyWiFiNetwork {
        NearbyWiFiNetwork(
            id: id,
            ssid: id,
            rssi: rssi,
            security: security,
            isCurrent: isCurrent
        )
    }
}

private enum TestError: Error {
    case failed
}

private final class FakeSystemPasswords: SystemWiFiPasswordReading, @unchecked Sendable {
    private let lock = NSLock()
    private let known: Set<String>
    private let password: String?
    private var readCount = 0

    init(known: Set<String>, password: String?) { self.known = known; self.password = password }

    var reads: Int { lock.withLock { readCount } }
    func isKnown(ssid: String) -> Bool { known.contains(ssid) }
    func password(forSSID ssid: String) -> String? { lock.withLock { readCount += 1; return password } }
}

private final class FakePasswordStore: WiFiPasswordStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var passwords: [String: String]

    init(_ passwords: [String: String] = [:]) { self.passwords = passwords }

    var saved: [String: String] { lock.withLock { passwords } }
    func password(forSSID ssid: String) -> String? { lock.withLock { passwords[ssid] } }
    func save(_ password: String, forSSID ssid: String) { lock.withLock { passwords[ssid] = password } }
    func forget(ssid: String) { lock.withLock { passwords[ssid] = nil } }
}

private actor TestNearbyWiFiProvider: NearbyWiFiProviding {
    private(set) var scanCallCount = 0
    private(set) var associationCallCount = 0
    private(set) var lastPassword: String?

    private let scanResult: NearbyWiFiScanResult
    private let scanError: Error?
    private let associationError: Error?
    private let suspendScan: Bool
    private let suspendAssociation: Bool
    private var scanStarted = false
    private var associationStarted = false
    private var scanContinuation: CheckedContinuation<Void, Never>?
    private var associationContinuation: CheckedContinuation<Void, Never>?

    init(
        scanResult: NearbyWiFiScanResult = NearbyWiFiScanResult(isWiFiPoweredOn: true, networks: []),
        scanError: Error? = nil,
        associationError: Error? = nil,
        suspendScan: Bool = false,
        suspendAssociation: Bool = false
    ) {
        self.scanResult = scanResult
        self.scanError = scanError
        self.associationError = associationError
        self.suspendScan = suspendScan
        self.suspendAssociation = suspendAssociation
    }

    func scan() async throws -> NearbyWiFiScanResult {
        scanCallCount += 1
        scanStarted = true
        if suspendScan && scanCallCount == 1 {
            await withCheckedContinuation { scanContinuation = $0 }
        }
        if let scanError { throw scanError }
        return scanResult
    }

    func associate(networkID: String, password: String?) async throws {
        associationCallCount += 1
        lastPassword = password
        associationStarted = true
        if suspendAssociation {
            await withCheckedContinuation { associationContinuation = $0 }
        }
        if let associationError { throw associationError }
    }

    func waitUntilScanStarted() async {
        while !scanStarted { await Task.yield() }
    }

    func waitUntilAssociationStarted() async {
        while !associationStarted { await Task.yield() }
    }

    func resumeScan() {
        scanContinuation?.resume()
        scanContinuation = nil
    }

    func resumeAssociation() {
        associationContinuation?.resume()
        associationContinuation = nil
    }
}

// MARK: - D10: one connection change at a time

@MainActor
final class HotspotStoreWiringTests: XCTestCase {
    private let phone = InstantHotspotDevice(id: "phone-1", name: "J Dog", battery: 75, bars: 2, networkType: 8)

    private func makeStore(
        nearby: TestNearbyWiFiProvider = TestNearbyWiFiProvider(),
        hotspot: FakeHotspotProvider,
        joiner: FakeHotspotJoiner = FakeHotspotJoiner()
    ) -> SystemStatusStore {
        // Never a real scan, join or browse, and never `setWiFiPower` (it would switch the real Wi-Fi).
        SystemStatusStore(
            startServices: false,
            nearbyWiFiProvider: nearby,
            hotspotProvider: hotspot,
            hotspotJoiner: joiner
        )
    }

    private func waitUntil(_ condition: () async -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<500 {
            if await condition() { return }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        XCTFail("Condition never became true", file: file, line: line)
    }

    func testStartAndStopReachTheProvider() {
        let hotspot = FakeHotspotProvider(devices: [phone])
        let store = makeStore(hotspot: hotspot)

        store.startHotspotBrowsing()
        XCTAssertEqual(hotspot.startCount, 1)
        XCTAssertEqual(store.instantHotspotController.devices, [phone])

        store.stopHotspotBrowsing()
        XCTAssertEqual(hotspot.stopCount, 1)
        XCTAssertTrue(store.instantHotspotController.devices.isEmpty)
    }

    func testJoinHotspotIsRefusedWhileTheNearbyControllerIsBusy() async {
        let nearby = TestNearbyWiFiProvider(suspendScan: true)
        let hotspot = FakeHotspotProvider(devices: [phone])
        let store = makeStore(nearby: nearby, hotspot: hotspot)
        store.startHotspotBrowsing()

        let scan = Task { await store.refreshNearbyWiFi() }
        await nearby.waitUntilScanStarted()
        XCTAssertTrue(store.nearbyWiFiController.isBusy)

        let joined = await store.joinHotspot(phone)
        XCTAssertFalse(joined)
        XCTAssertEqual(hotspot.enableCount, 0)
        XCTAssertEqual(store.instantHotspotController.state, .idle)

        await nearby.resumeScan()
        await scan.value
    }

    func testNearbyJoinAndRefreshAreRefusedWhileAHotspotJoinRuns() async {
        let nearby = TestNearbyWiFiProvider()
        let hotspot = FakeHotspotProvider(devices: [phone], suspendEnable: true)
        let store = makeStore(nearby: nearby, hotspot: hotspot)
        store.startHotspotBrowsing()

        let join = Task { await store.joinHotspot(phone) }
        await waitUntil { hotspot.enableCount == 1 }
        XCTAssertTrue(store.instantHotspotController.isJoining)

        let open = NearbyWiFiNetwork(id: "cafe", ssid: "Cafe", rssi: -50, security: .open, isCurrent: false)
        let joinedNearby = await store.joinNearbyWiFi(open, password: nil)
        XCTAssertFalse(joinedNearby)
        await store.refreshNearbyWiFi()
        await store.scanNearbyWiFiIfNeeded()
        let scans = await nearby.scanCallCount
        let associations = await nearby.associationCallCount
        XCTAssertEqual(scans, 0)
        XCTAssertEqual(associations, 0)

        hotspot.resumeEnable()
        let joined = await join.value
        XCTAssertTrue(joined)
    }

    func testSuccessfulHotspotJoinLeadsToExactlyOneRescan() async {
        let nearby = TestNearbyWiFiProvider()
        let hotspot = FakeHotspotProvider(devices: [phone])
        let joiner = FakeHotspotJoiner()
        let store = makeStore(nearby: nearby, hotspot: hotspot, joiner: joiner)
        store.startHotspotBrowsing()

        let joined = await store.joinHotspot(phone)
        XCTAssertTrue(joined)
        let joinCount = await joiner.joinCount
        XCTAssertEqual(joinCount, 1)

        await waitUntil { await nearby.scanCallCount == 1 }
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 30_000_000)
        let scans = await nearby.scanCallCount
        XCTAssertEqual(scans, 1)
        XCTAssertEqual(store.instantHotspotController.state, .success(deviceID: phone.id))
    }
}

@MainActor
private final class FakeHotspotProvider: InstantHotspotProviding {
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var enableCount = 0
    private let devices: [InstantHotspotDevice]
    private let suspendEnable: Bool
    private var continuation: CheckedContinuation<Void, Never>?

    init(devices: [InstantHotspotDevice], suspendEnable: Bool = false) {
        self.devices = devices
        self.suspendEnable = suspendEnable
    }

    func start(onDevices: @escaping @MainActor ([InstantHotspotDevice]) -> Void) -> Bool {
        startCount += 1
        onDevices(devices)
        return true
    }

    func stop() { stopCount += 1 }

    func enable(deviceID: String) async throws -> HotspotCredentials {
        enableCount += 1
        if suspendEnable { await withCheckedContinuation { continuation = $0 } }
        return HotspotCredentials(ssid: "J Dog", password: "secret")
    }

    func resumeEnable() {
        continuation?.resume()
        continuation = nil
    }
}

private actor FakeHotspotJoiner: HotspotNetworkJoining {
    private(set) var joinCount = 0

    func join(ssid: String, password: String) async throws {
        joinCount += 1
    }
}
