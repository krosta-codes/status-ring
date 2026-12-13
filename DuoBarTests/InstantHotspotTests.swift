import XCTest
@testable import DuoBar

@MainActor
final class InstantHotspotTests: XCTestCase {
    // MARK: Labels and limits

    func testNetworkLabelTable() {
        let expected: [Int: String?] = [
            0: nil, 1: "1x", 2: "GPRS", 3: "EDGE", 4: "3G", 5: "HSDPA", 6: "4G", 7: "LTE", 8: "5G", 9: nil, 99: nil, -1: nil
        ]
        for (type, label) in expected {
            XCTAssertEqual(device("x", networkType: type).networkLabel, label, "type \(type)")
        }
    }

    func testBarsAndBatteryLimits() {
        XCTAssertNil(InstantHotspotDevice.clampedBars(nil))
        XCTAssertEqual(InstantHotspotDevice.clampedBars(-3), 0)
        XCTAssertEqual(InstantHotspotDevice.clampedBars(0), 0)
        XCTAssertEqual(InstantHotspotDevice.clampedBars(2), 2)
        XCTAssertEqual(InstantHotspotDevice.clampedBars(4), 4)
        XCTAssertEqual(InstantHotspotDevice.clampedBars(9), 4)

        XCTAssertNil(InstantHotspotDevice.validBattery(nil))
        XCTAssertNil(InstantHotspotDevice.validBattery(-1))
        XCTAssertEqual(InstantHotspotDevice.validBattery(0), 0)
        XCTAssertEqual(InstantHotspotDevice.validBattery(100), 100)
        XCTAssertNil(InstantHotspotDevice.validBattery(101))
    }

    // MARK: Controller, normal path

    func testEnableJoinSuccessThenIdleAfterNetworkChange() async {
        let rig = Rig()
        rig.provider.enableBehavior = { _ in Rig.credentials }
        var changed = 0
        rig.controller.onNetworkChanged = { changed += 1 }
        rig.startWithDevices(["a"])

        let ok = await rig.controller.join(deviceID: "a")

        XCTAssertTrue(ok)
        XCTAssertEqual(rig.controller.state, .success(deviceID: "a"))
        XCTAssertEqual(changed, 1)
        XCTAssertEqual(rig.joiner.joinedSSIDs, ["J Dog"])
        XCTAssertFalse(rig.controller.isJoining)

        rig.controller.networkStatusChanged(isOnHotspot: false)
        XCTAssertEqual(rig.controller.state, .success(deviceID: "a"))
        rig.controller.networkStatusChanged(isOnHotspot: true)
        XCTAssertEqual(rig.controller.state, .idle)
    }

    func testSuccessIsClearedByClearTransientStateAndByNextJoin() async {
        let rig = Rig()
        rig.provider.enableBehavior = { _ in Rig.credentials }
        rig.startWithDevices(["a"])
        await rig.controller.join(deviceID: "a")
        rig.controller.clearTransientState()
        XCTAssertEqual(rig.controller.state, .idle)

        await rig.controller.join(deviceID: "a")
        XCTAssertEqual(rig.controller.state, .success(deviceID: "a"))
        rig.provider.enableBehavior = { _ in throw InstantHotspotError.unavailable }
        await rig.controller.join(deviceID: "a")
        XCTAssertEqual(rig.controller.state, .failure(message: localized("Hotspot did not turn on")))
        rig.controller.clearTransientState()
        XCTAssertEqual(rig.controller.state, .idle)
    }

    func testRetryAfterOneFailedEnable() async {
        let rig = Rig()
        rig.provider.enableBehavior = { call in
            if call == 0 { throw InstantHotspotError.enableFailed }
            return Rig.credentials
        }
        rig.startWithDevices(["a"])

        let ok = await rig.controller.join(deviceID: "a")

        XCTAssertTrue(ok)
        XCTAssertEqual(rig.provider.enableCalls.count, 2)
        XCTAssertEqual(rig.controller.state, .success(deviceID: "a"))
    }

    func testNoThirdEnableAttempt() async {
        let rig = Rig()
        rig.provider.enableBehavior = { _ in throw InstantHotspotError.enableFailed }
        rig.startWithDevices(["a"])

        let ok = await rig.controller.join(deviceID: "a")

        XCTAssertFalse(ok)
        XCTAssertEqual(rig.provider.enableCalls.count, 2)
        XCTAssertEqual(rig.controller.state, .failure(message: localized("Hotspot did not turn on")))
    }

    func testUnavailableAndDeviceGoneAreNotRetried() async {
        for error in [InstantHotspotError.unavailable, .deviceGone] {
            let rig = Rig()
            rig.provider.enableBehavior = { _ in throw error }
            rig.startWithDevices(["a"])
            let ok = await rig.controller.join(deviceID: "a")
            XCTAssertFalse(ok)
            XCTAssertEqual(rig.provider.enableCalls.count, 1, "\(error)")
            XCTAssertEqual(rig.controller.state, .failure(message: localized("Hotspot did not turn on")))
        }
    }

    func testJoinErrorsEndInFailureWithShortMessage() async {
        let cases: [(InstantHotspotError, String)] = [
            (.networkNotFound, "Hotspot network not found"),
            (.joinFailed, "Unable to Join"),
            (.cancelled, "Unable to Join")
        ]
        for (error, key) in cases {
            let rig = Rig()
            rig.provider.enableBehavior = { _ in Rig.credentials }
            rig.joiner.mode = .fail(error)
            rig.startWithDevices(["a"])
            let ok = await rig.controller.join(deviceID: "a")
            XCTAssertFalse(ok)
            XCTAssertEqual(rig.controller.state, .failure(message: localized(key)), "\(error)")
        }
    }

    func testSecondJoinAndUnknownDeviceAreRefused() async {
        let rig = Rig()
        let gate = Gate()
        rig.provider.enableBehavior = { _ in
            try await gate.waitCancellable()
            return Rig.credentials
        }
        rig.startWithDevices(["a", "b"])

        let first = Task { await rig.controller.join(deviceID: "a") }
        await waitUntil { rig.provider.enableCalls.count == 1 }
        XCTAssertTrue(rig.controller.isJoining)

        let second = await rig.controller.join(deviceID: "b")
        let unknown = await rig.controller.join(deviceID: "zzz")
        XCTAssertFalse(second)
        XCTAssertFalse(unknown)
        XCTAssertEqual(rig.provider.enableCalls.count, 1)

        gate.open()
        let firstResult = await first.value
        XCTAssertTrue(firstResult)
        let unknownIdle = await rig.controller.join(deviceID: "zzz")
        XCTAssertFalse(unknownIdle)
    }

    // MARK: Controller, time limits and late results

    func testEnableTimeLimitEndsInFailureAndCancelsTheEnable() async {
        let rig = Rig()
        let gate = Gate()
        rig.provider.enableBehavior = { _ in
            try await gate.waitCancellable()
            return Rig.credentials
        }
        rig.startWithDevices(["a"])

        let task = Task { await rig.controller.join(deviceID: "a") }
        await waitUntil { rig.sleeper.hasWaiter(limit: 35) }
        rig.sleeper.fire(limit: 35)
        let ok = await task.value

        XCTAssertFalse(ok)
        XCTAssertEqual(rig.controller.state, .failure(message: localized("Hotspot did not turn on")))
        await waitUntil { gate.cancelledWaiters == 1 }
        XCTAssertEqual(rig.joiner.joinedSSIDs, [])
    }

    func testJoinTimeLimitCancelsTheJoinerAndDoesNotWaitForIt() async {
        let rig = Rig()
        rig.provider.enableBehavior = { _ in Rig.credentials }
        let gate = Gate()
        rig.joiner.mode = .scanThenAssociate(gate)
        rig.startWithDevices(["a"])

        let task = Task { await rig.controller.join(deviceID: "a") }
        await waitUntil { rig.joiner.startedCount == 1 && rig.sleeper.hasWaiter(limit: 25) }
        rig.sleeper.fire(limit: 25)
        let ok = await task.value

        // The joiner is still blocked in its scan, yet the controller already shows the failure.
        XCTAssertFalse(ok)
        XCTAssertEqual(rig.controller.state, .failure(message: localized("Hotspot network not found")))
        XCTAssertEqual(rig.joiner.finishedCount, 0)

        gate.open()
        await waitUntil { rig.joiner.finishedCount == 1 }
        XCTAssertEqual(rig.joiner.sawCancellationBeforeAssociate, true)
        XCTAssertEqual(rig.joiner.associateCount, 0, "must not associate after the time limit")
        XCTAssertEqual(rig.changedCount, 0)
    }

    func testLateSuccessAfterTimeLimitCallsOnNetworkChanged() async {
        let rig = Rig()
        rig.provider.enableBehavior = { _ in Rig.credentials }
        let gate = Gate()
        rig.joiner.mode = .blockedAssociate(gate)
        rig.startWithDevices(["a"])

        let task = Task { await rig.controller.join(deviceID: "a") }
        await waitUntil { rig.joiner.startedCount == 1 && rig.sleeper.hasWaiter(limit: 25) }
        rig.sleeper.fire(limit: 25)
        let ok = await task.value
        XCTAssertFalse(ok)
        XCTAssertEqual(rig.controller.state, .failure(message: localized("Hotspot network not found")))
        XCTAssertEqual(rig.changedCount, 0)

        gate.open()
        await waitUntil { rig.changedCount == 1 }
        XCTAssertEqual(rig.joiner.associateCount, 1)
        XCTAssertEqual(rig.controller.state, .idle, "the failure line is wrong once the Mac joined")
    }

    func testResultOfAnOldJoinNeverChangesTheStateOfANewerJoin() async {
        let rig = Rig()
        let gate1 = Gate()
        let gate2 = Gate()
        rig.provider.enableBehavior = { call in
            try await (call == 0 ? gate1 : gate2).waitCancellable()
            return Rig.credentials
        }
        rig.startWithDevices(["a", "b"])

        let first = Task { await rig.controller.join(deviceID: "a") }
        await waitUntil { rig.provider.enableCalls.count == 1 }
        rig.controller.abort()
        rig.startWithDevices(["a", "b"])
        // A new join starts before the old one got to run again.
        let second = Task { await rig.controller.join(deviceID: "b") }
        let firstResult = await first.value
        XCTAssertFalse(firstResult)
        XCTAssertEqual(rig.controller.state, .joining(deviceID: "b"))

        gate2.open()
        let secondResult = await second.value
        XCTAssertTrue(secondResult)
        XCTAssertEqual(rig.controller.state, .success(deviceID: "b"))
    }

    func testResultOfAnOldJoinPhaseNeverChangesTheStateOfANewerJoin() async {
        let rig = Rig()
        let enableGate = Gate()
        let joinerGate = Gate()
        rig.provider.enableBehavior = { call in
            if call == 1 { try await enableGate.waitCancellable() }
            return Rig.credentials
        }
        rig.joiner.mode = .blockedAssociate(joinerGate)
        rig.startWithDevices(["a", "b"])

        let first = Task { await rig.controller.join(deviceID: "a") }
        await waitUntil { rig.joiner.startedCount == 1 }
        rig.controller.abort()
        rig.startWithDevices(["a", "b"])
        let second = Task { await rig.controller.join(deviceID: "b") }
        let firstResult = await first.value
        XCTAssertFalse(firstResult)
        XCTAssertEqual(rig.controller.state, .joining(deviceID: "b"))

        // The old associate finishes anyway: the network changed, the state of join 2 stays.
        joinerGate.open()
        await waitUntil { rig.changedCount == 1 }
        XCTAssertEqual(rig.controller.state, .joining(deviceID: "b"))

        enableGate.open()
        _ = await second.value
        XCTAssertEqual(rig.controller.state, .success(deviceID: "b"))
    }

    // MARK: Controller, browsing

    func testDeviceCallbackAfterStopIsIgnored() {
        let rig = Rig()
        rig.startWithDevices(["a"])
        XCTAssertEqual(rig.controller.devices.map(\.id), ["a"])

        rig.controller.stop()
        XCTAssertEqual(rig.controller.devices, [])
        XCTAssertEqual(rig.provider.stopCount, 1)

        rig.provider.emit([device("late")])
        XCTAssertEqual(rig.controller.devices, [])
    }

    func testStopDuringJoinReachesTheProviderOnlyAfterTheJoinEnded() async {
        let rig = Rig()
        rig.provider.enableBehavior = { _ in Rig.credentials }
        let gate = Gate()
        rig.joiner.mode = .blockedAssociate(gate)
        rig.startWithDevices(["a"])

        let task = Task { await rig.controller.join(deviceID: "a") }
        await waitUntil { rig.joiner.startedCount == 1 }
        rig.controller.stop()

        XCTAssertEqual(rig.controller.devices, [])
        XCTAssertEqual(rig.provider.stopCount, 0, "the XPC connection must live until the join ended")
        rig.provider.emit([device("late")])
        XCTAssertEqual(rig.controller.devices, [])

        gate.open()
        let ok = await task.value
        XCTAssertTrue(ok)
        XCTAssertEqual(rig.provider.stopCount, 1)
    }

    func testStopDuringJoinIsAlsoDeferredOverFailure() async {
        let rig = Rig()
        rig.provider.enableBehavior = { _ in Rig.credentials }
        rig.joiner.mode = .blockedAssociate(Gate())
        rig.startWithDevices(["a"])

        let task = Task { await rig.controller.join(deviceID: "a") }
        await waitUntil { rig.joiner.startedCount == 1 && rig.sleeper.hasWaiter(limit: 25) }
        rig.controller.stop()
        XCTAssertEqual(rig.provider.stopCount, 0)
        rig.sleeper.fire(limit: 25)
        _ = await task.value
        XCTAssertEqual(rig.provider.stopCount, 1)
    }

    func testStartDuringPendingStopCancelsTheStop() async {
        let rig = Rig()
        rig.provider.enableBehavior = { _ in Rig.credentials }
        let gate = Gate()
        rig.joiner.mode = .blockedAssociate(gate)
        rig.startWithDevices(["a"])

        let task = Task { await rig.controller.join(deviceID: "a") }
        await waitUntil { rig.joiner.startedCount == 1 }
        rig.controller.stop()
        rig.controller.start()
        rig.provider.emit([device("a"), device("c")])
        XCTAssertEqual(rig.controller.devices.map(\.id), ["a", "c"])

        gate.open()
        _ = await task.value
        XCTAssertEqual(rig.provider.stopCount, 0)
        XCTAssertEqual(rig.controller.devices.map(\.id), ["a", "c"])
    }

    func testMissingApiLeavesNoDevices() {
        let rig = Rig()
        rig.provider.startResult = false
        rig.controller.start()
        XCTAssertEqual(rig.controller.devices, [])
    }

    func testAbortCancelsARunningJoinAndStopsTheProvider() async {
        let rig = Rig()
        let gate = Gate()
        rig.provider.enableBehavior = { _ in
            try await gate.waitCancellable()
            return Rig.credentials
        }
        rig.startWithDevices(["a"])

        let task = Task { await rig.controller.join(deviceID: "a") }
        await waitUntil { rig.provider.enableCalls.count == 1 }
        rig.controller.abort()

        XCTAssertEqual(rig.controller.state, .idle)
        XCTAssertEqual(rig.provider.stopCount, 1)
        XCTAssertEqual(rig.controller.devices, [])
        let ok = await task.value
        XCTAssertFalse(ok)
        XCTAssertEqual(rig.controller.state, .idle)
        XCTAssertEqual(gate.cancelledWaiters, 1)
    }

    // MARK: Sections

    func testJoinedPhoneIsOneCurrentRowFirstAndNotUnderNearby() {
        let networks = [
            network("home", "Home", rssi: -40),
            network("phone", "J Dog", rssi: -50, isCurrent: true)
        ]
        let devices = [device("other", name: "Other"), device("a", name: "J Dog")]

        let result = HotspotSections.build(networks: networks, devices: devices, currentIsHotspot: true, currentSSID: "J Dog")

        XCTAssertEqual(result.hotspots.map(\.id), ["a", "other"])
        XCTAssertEqual(result.hotspots[0].isCurrent, true)
        XCTAssertEqual(result.hotspots[0].device?.id, "a")
        XCTAssertEqual(result.hotspots[0].network?.id, "phone")
        XCTAssertEqual(result.hotspots[1].isCurrent, false)
        XCTAssertEqual(result.nearby.map(\.id), ["home"])
    }

    func testDecomposedAndComposedUmlautNamesMatch() {
        let composed = "Jürek\u{00F6}"
        let decomposed = "Ju\u{0308}rek" + "o\u{0308}"
        XCTAssertNotEqual(Array(composed.utf8), Array(decomposed.utf8))
        let networks = [network("phone", decomposed, rssi: -50, isCurrent: true)]
        let devices = [device("a", name: composed)]

        let result = HotspotSections.build(networks: networks, devices: devices, currentIsHotspot: true, currentSSID: decomposed)

        XCTAssertEqual(result.hotspots.map(\.id), ["a"])
        XCTAssertTrue(result.hotspots[0].isCurrent)
        XCTAssertEqual(result.nearby, [])
    }

    func testTwoPhonesWithTheSameNameStayTwoRowsAndOnlyOneIsCurrent() {
        let networks = [network("phone", "iPhone", rssi: -50, isCurrent: true)]
        let devices = [device("a", name: "iPhone"), device("b", name: "iPhone")]

        let result = HotspotSections.build(networks: networks, devices: devices, currentIsHotspot: true, currentSSID: "iPhone")

        XCTAssertEqual(result.hotspots.count, 2)
        XCTAssertEqual(result.hotspots.filter(\.isCurrent).count, 1)
        XCTAssertEqual(Set(result.hotspots.map(\.id)), ["a", "b"])
        XCTAssertEqual(result.hotspots[0].isCurrent, true)
    }

    func testJoinedHotspotWithoutMatchingDeviceKeepsItsOwnRow() {
        let networks = [
            network("phone", "Friend", rssi: -50, isCurrent: true),
            network("home", "Home", rssi: -60)
        ]
        let devices = [device("a", name: "J Dog")]

        let result = HotspotSections.build(networks: networks, devices: devices, currentIsHotspot: true, currentSSID: "Friend")

        XCTAssertEqual(result.hotspots.map(\.id), ["phone", "a"])
        XCTAssertEqual(result.hotspots[0].isCurrent, true)
        XCTAssertNil(result.hotspots[0].device)
        XCTAssertEqual(result.hotspots[0].network?.id, "phone")
        XCTAssertEqual(result.nearby.map(\.id), ["home"])
    }

    func testHiddenSSIDBehavesLikeBefore() {
        let networks = [
            network("phone", "J Dog", rssi: -50, isCurrent: true),
            network("home", "Home", rssi: -60)
        ]
        let devices = [device("a", name: "J Dog")]

        let result = HotspotSections.build(networks: networks, devices: devices, currentIsHotspot: true, currentSSID: nil)

        // 2.3.1 split result plus plain device rows, nothing matched by name.
        XCTAssertEqual(result.hotspots.map(\.id), ["phone", "a"])
        XCTAssertEqual(result.hotspots.map(\.isCurrent), [true, false])
        XCTAssertEqual(result.nearby.map(\.id), ["home"])
    }

    func testJoinedPhoneNotYetInScanStillGetsOneCurrentRow() {
        let devices = [device("a", name: "J Dog")]

        let result = HotspotSections.build(networks: [], devices: devices, currentIsHotspot: true, currentSSID: "J Dog")

        XCTAssertEqual(result.hotspots.map(\.id), ["a"])
        XCTAssertTrue(result.hotspots[0].isCurrent)
        XCTAssertNil(result.hotspots[0].network)
        XCTAssertEqual(result.nearby, [])
    }

    func testPhoneWithHotspotOnIsNotListedTwice() {
        let networks = [
            network("phone", "J Dog", rssi: -45),
            network("home", "Home", rssi: -60)
        ]
        let devices = [device("a", name: "J Dog")]

        let result = HotspotSections.build(networks: networks, devices: devices, currentIsHotspot: false, currentSSID: "Home")

        XCTAssertEqual(result.hotspots.map(\.id), ["a"])
        XCTAssertFalse(result.hotspots[0].isCurrent)
        XCTAssertEqual(result.nearby.map(\.id), ["home"])
    }

    func testWithoutDevicesTheResultEqualsTheOldSplit() {
        let networks = [
            network("phone", "J Dog", rssi: -50, isCurrent: true),
            network("home", "Home", rssi: -60)
        ]
        let split = NearbyWiFiSections.split(networks, currentIsHotspot: true)

        let result = HotspotSections.build(networks: networks, devices: [], currentIsHotspot: true, currentSSID: "J Dog")

        XCTAssertEqual(result.hotspots.map(\.id), [split.hotspot?.id].compactMap { $0 })
        XCTAssertEqual(result.nearby, split.nearby)
    }

    // MARK: Credentials

    func testNoTextualFormOfTheCredentialsContainsThePassword() {
        let secret = "s3cr3t-pw-\(UUID().uuidString)"
        let credentials = HotspotCredentials(ssid: "J Dog", password: secret)
        var dumped = ""
        dump(credentials, to: &dumped)

        XCTAssertFalse(String(describing: credentials).contains(secret))
        XCTAssertFalse(String(reflecting: credentials).contains(secret))
        XCTAssertFalse("\(credentials)".contains(secret))
        XCTAssertFalse(dumped.contains(secret))
        XCTAssertFalse(String(describing: Mirror(reflecting: credentials).children.map { "\($0.value)" }).contains(secret))
    }

    func testControllerStateNeverCarriesThePassword() async {
        let secret = "s3cr3t-pw-\(UUID().uuidString)"
        let rig = Rig()
        rig.provider.enableBehavior = { _ in HotspotCredentials(ssid: "J Dog", password: secret) }
        rig.startWithDevices(["a"])
        await rig.controller.join(deviceID: "a")
        XCTAssertFalse(String(describing: rig.controller.state).contains(secret))
        rig.joiner.mode = .fail(.joinFailed)
        await rig.controller.join(deviceID: "a")
        XCTAssertFalse(String(describing: rig.controller.state).contains(secret))
        XCTAssertEqual(rig.joiner.lastPasswordLength, secret.count)
    }

    // MARK: Helpers

    private func device(_ id: String, name: String = "J Dog", networkType: Int = 8) -> InstantHotspotDevice {
        InstantHotspotDevice(id: id, name: name, battery: 75, bars: 3, networkType: networkType)
    }

    private func network(_ id: String, _ ssid: String, rssi: Int, isCurrent: Bool = false) -> NearbyWiFiNetwork {
        NearbyWiFiNetwork(id: id, ssid: ssid, rssi: rssi, security: .personal, isCurrent: isCurrent)
    }

    /// Yields until the condition holds. Fails instead of hanging.
    private func waitUntil(
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async {
        for round in 0..<20_000 {
            if condition() { return }
            if round % 50 == 49 {
                try? await Task.sleep(nanoseconds: 1_000_000)
            } else {
                await Task.yield()
            }
        }
        XCTFail("condition never became true", file: file, line: line)
    }
}

// MARK: - Fakes

@MainActor
private final class Rig {
    static let credentials = HotspotCredentials(ssid: "J Dog", password: "test-password")

    let provider = FakeProvider()
    let joiner = FakeJoiner()
    let sleeper = FakeSleeper()
    private(set) var controller: InstantHotspotController!
    private(set) var changedCount = 0

    init() {
        let sleeper = sleeper
        controller = InstantHotspotController(
            provider: provider,
            joiner: joiner,
            sleep: { try await sleeper.sleep($0) }
        )
        controller.onNetworkChanged = { [unowned self] in changedCount += 1 }
    }

    func startWithDevices(_ ids: [String]) {
        controller.start()
        provider.emit(ids.map { InstantHotspotDevice(id: $0, name: "J Dog", battery: 75, bars: 3, networkType: 8) })
    }
}

@MainActor
private final class FakeProvider: InstantHotspotProviding {
    var startResult = true
    var enableBehavior: (Int) async throws -> HotspotCredentials = { _ in throw InstantHotspotError.unavailable }
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var enableCalls: [String] = []
    private var handler: (@MainActor ([InstantHotspotDevice]) -> Void)?

    func start(onDevices: @escaping @MainActor ([InstantHotspotDevice]) -> Void) -> Bool {
        startCount += 1
        guard startResult else { return false }
        handler = onDevices
        return true
    }

    func stop() { stopCount += 1 }

    func enable(deviceID: String) async throws -> HotspotCredentials {
        let call = enableCalls.count
        enableCalls.append(deviceID)
        return try await enableBehavior(call)
    }

    func emit(_ devices: [InstantHotspotDevice]) { handler?(devices) }
}

private final class FakeJoiner: HotspotNetworkJoining, @unchecked Sendable {
    enum Mode {
        case succeed
        case fail(InstantHotspotError)
        /// Like the scan retry: blocks until the gate opens, then checks for cancellation before it associates.
        case scanThenAssociate(Gate)
        /// Like a running associate: cannot be cancelled and succeeds when the gate opens.
        case blockedAssociate(Gate)
    }

    private let lock = NSLock()
    private var _mode: Mode = .succeed
    private var _started = 0
    private var _finished = 0
    private var _associated = 0
    private var _ssids: [String] = []
    private var _sawCancellation: Bool?
    private var _lastPasswordLength: Int?

    var mode: Mode {
        get { lock.withLock { _mode } }
        set { lock.withLock { _mode = newValue } }
    }
    var startedCount: Int { lock.withLock { _started } }
    var finishedCount: Int { lock.withLock { _finished } }
    var associateCount: Int { lock.withLock { _associated } }
    var joinedSSIDs: [String] { lock.withLock { _ssids } }
    var sawCancellationBeforeAssociate: Bool? { lock.withLock { _sawCancellation } }
    var lastPasswordLength: Int? { lock.withLock { _lastPasswordLength } }

    func join(ssid: String, password: String) async throws {
        let current = lock.withLock { () -> Mode in
            _started += 1
            _ssids.append(ssid)
            _lastPasswordLength = password.count
            return _mode
        }
        defer { lock.withLock { _finished += 1 } }
        switch current {
        case .succeed:
            lock.withLock { _associated += 1 }
        case .fail(let error):
            throw error
        case .scanThenAssociate(let gate):
            await gate.waitUncancellable()
            let cancelled = Task.isCancelled
            lock.withLock { _sawCancellation = cancelled }
            if cancelled { throw InstantHotspotError.cancelled }
            lock.withLock { _associated += 1 }
        case .blockedAssociate(let gate):
            await gate.waitUncancellable()
            lock.withLock { _associated += 1 }
        }
    }
}

/// One-shot latch. `waitCancellable` throws when the waiting task is cancelled, `waitUncancellable` does not.
private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var waiters: [UUID: CheckedContinuation<Void, Error>] = [:]
    private var cancelled = 0

    var cancelledWaiters: Int { lock.withLock { cancelled } }

    func open() {
        let toResume = lock.withLock { () -> [CheckedContinuation<Void, Error>] in
            isOpen = true
            let all = Array(waiters.values)
            waiters = [:]
            return all
        }
        toResume.forEach { $0.resume() }
    }

    func waitUncancellable() async {
        try? await wait(honoringCancellation: false)
    }

    func waitCancellable() async throws {
        try await wait(honoringCancellation: true)
    }

    private func wait(honoringCancellation: Bool) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let action = lock.withLock { () -> Result<Void, Error>? in
                    if isOpen { return .success(()) }
                    if honoringCancellation && Task.isCancelled {
                        cancelled += 1
                        return .failure(CancellationError())
                    }
                    waiters[id] = continuation
                    return nil
                }
                if let action { continuation.resume(with: action) }
            }
        } onCancel: {
            guard honoringCancellation else { return }
            let continuation = lock.withLock { () -> CheckedContinuation<Void, Error>? in
                guard let waiting = waiters.removeValue(forKey: id) else { return nil }
                cancelled += 1
                return waiting
            }
            continuation?.resume(throwing: CancellationError())
        }
    }
}

/// Injected sleep: never waits in real time, the test fires it by the limit it was asked for.
private final class FakeSleeper: @unchecked Sendable {
    private let lock = NSLock()
    private var waiters: [UUID: (limit: TimeInterval, continuation: CheckedContinuation<Void, Error>)] = [:]

    func hasWaiter(limit: TimeInterval) -> Bool {
        lock.withLock { waiters.values.contains { $0.limit == limit } }
    }

    func fire(limit: TimeInterval) {
        let continuation = lock.withLock { () -> CheckedContinuation<Void, Error>? in
            guard let entry = waiters.first(where: { $0.value.limit == limit }) else { return nil }
            waiters.removeValue(forKey: entry.key)
            return entry.value.continuation
        }
        continuation?.resume()
    }

    func sleep(_ limit: TimeInterval) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let cancelledAlready = lock.withLock { () -> Bool in
                    if Task.isCancelled { return true }
                    waiters[id] = (limit, continuation)
                    return false
                }
                if cancelledAlready { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let entry = lock.withLock { waiters.removeValue(forKey: id) }
            entry?.continuation.resume(throwing: CancellationError())
        }
    }
}
