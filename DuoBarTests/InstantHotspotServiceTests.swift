import XCTest
@testable import DuoBar

private typealias Completion = @convention(block) (AnyObject?, AnyObject?) -> Void

/// Stands in for SFRemoteHotspotSession.
private final class FakeSession: NSObject {
    var delegate: AnyObject?
    var started = 0
    var stopped = 0
    var blocks: [AnyObject] = []
    var enabledDevices: [AnyObject] = []

    @objc(setDelegate:) func setDelegate(_ delegate: AnyObject?) { self.delegate = delegate }
    @objc(startBrowsing) func startBrowsing() { started += 1 }
    @objc(stopBrowsing) func stopBrowsing() { stopped += 1 }
    @objc(enableRemoteHotspotForDevice:withCompletionHandler:)
    func enable(_ device: AnyObject?, handler: AnyObject?) {
        if let device { enabledDevices.append(device) }
        if let handler { blocks.append(handler) }
    }

    func call(_ index: Int, info: AnyObject?, error: AnyObject?) {
        let block = unsafeBitCast(blocks[index], to: Completion.self)
        block(info, error)
    }

    func deliver(_ devices: [NSObject]) {
        _ = delegate?.perform(NSSelectorFromString("session:updatedFoundDevices:"), with: self, with: devices as NSArray)
    }
}

private final class FakeDevice: NSObject {
    @objc var deviceName: String?
    @objc var deviceIdentifier: String?
    @objc var batteryLife: NSNumber?
    @objc var signalStrength: NSNumber?
    @objc var networkType: NSNumber?

    init(name: String?, id: String? = nil, battery: Int? = nil, bars: Int? = nil, type: Int? = nil) {
        deviceName = name
        deviceIdentifier = id
        batteryLife = battery.map { NSNumber(value: $0) }
        signalStrength = bars.map { NSNumber(value: $0) }
        networkType = type.map { NSNumber(value: $0) }
    }
}

private final class FakeInfo: NSObject {
    @objc var name: String?
    @objc var password: String?
    init(name: String?, password: String?) { self.name = name; self.password = password }
}

/// No hotspot selectors at all.
private final class EmptyObject: NSObject {}

@MainActor
final class InstantHotspotServiceTests: XCTestCase {
    private func makeService(_ session: NSObject?) -> InstantHotspotService {
        InstantHotspotService(sessionFactory: { session })
    }

    private func waitForMain() async {
        // Two hops: the delegate hops with a Task, then the test lets it run.
        for _ in 0..<5 { await Task.yield(); try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    private func expectError(_ expected: InstantHotspotError, _ work: () async throws -> Any,
                             file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await work()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? InstantHotspotError, expected, file: file, line: line)
        }
    }

    /// Starts the service with one known device and returns its id.
    private func startedService(_ session: FakeSession, devices: [FakeDevice]? = nil)
        async -> (InstantHotspotService, [InstantHotspotDevice]) {
        let service = makeService(session)
        var latest: [InstantHotspotDevice] = []
        XCTAssertTrue(service.start { latest = $0 })
        session.deliver(devices ?? [FakeDevice(name: "J Dog", id: "dev-1", battery: 75, bars: 3, type: 5)])
        await waitForMain()
        return (service, latest)
    }

    // MARK: Availability

    func testNilSessionMeansNotStartedAndUnavailable() async {
        let service = makeService(nil)
        var called = false
        XCTAssertFalse(service.start { _ in called = true })
        XCTAssertFalse(called)
        await expectError(.unavailable) { try await service.enable(deviceID: "x") }
    }

    func testObjectWithoutSelectorsIsUnavailableWithoutCrash() async {
        let service = makeService(EmptyObject())
        XCTAssertFalse(service.start { _ in })
        await expectError(.unavailable) { try await service.enable(deviceID: "x") }
        service.stop()
    }

    func testStopWithoutStartIsSafe() {
        makeService(FakeSession()).stop()
    }

    // MARK: Mapping

    func testDevicesAreMapped() async {
        let (_, devices) = await startedService(FakeSession())
        XCTAssertEqual(devices, [InstantHotspotDevice(id: "dev-1", name: "J Dog", battery: 75, bars: 3, networkType: 5)])
    }

    func testMissingKeysAndOutOfRangeValues() async {
        let session = FakeSession()
        let (_, devices) = await startedService(session, devices: [
            FakeDevice(name: "A", id: "a"),
            FakeDevice(name: "B", id: "b", battery: 150, bars: 9, type: 2),
            FakeDevice(name: "C", id: "c", battery: -1, bars: -3, type: 1),
            FakeDevice(name: "", id: "d"),
            FakeDevice(name: nil, id: "e")
        ])
        XCTAssertEqual(devices.map(\.id), ["a", "b", "c"])
        XCTAssertNil(devices[0].battery)
        XCTAssertNil(devices[0].bars)
        XCTAssertEqual(devices[0].networkType, 0)
        XCTAssertNil(devices[1].battery)
        XCTAssertEqual(devices[1].bars, 4)
        XCTAssertNil(devices[2].battery)
        XCTAssertEqual(devices[2].bars, 0)
    }

    func testMissingIdentifierUsesObjectIdentityAndSameNamesStayTwo() async {
        let first = FakeDevice(name: "Phone")
        let second = FakeDevice(name: "Phone")
        let (_, devices) = await startedService(FakeSession(), devices: [first, second])
        XCTAssertEqual(devices.count, 2)
        XCTAssertNotEqual(devices[0].id, devices[1].id)
        XCTAssertNotEqual(devices[0].id, "Phone")
    }

    func testObjectWithoutAnyKeyIsSkippedWithoutCrash() {
        let mapped = InstantHotspotService.mapDevices([EmptyObject()] as NSArray)
        XCTAssertTrue(mapped.isEmpty)
    }

    // MARK: Threads and generations

    func testCallbackFromBackgroundThreadIsDeliveredOnMain() async {
        let session = FakeSession()
        let service = makeService(session)
        let delivered = expectation(description: "delivered")
        var onMain = false
        XCTAssertTrue(service.start { _ in
            onMain = Thread.isMainThread
            delivered.fulfill()
        })
        let device = FakeDevice(name: "J Dog", id: "x")
        DispatchQueue.global().async { session.deliver([device]) }
        await fulfillment(of: [delivered], timeout: 5)
        XCTAssertTrue(onMain)
    }

    func testCallbackAfterStopIsIgnored() async {
        let session = FakeSession()
        let service = makeService(session)
        var count = 0
        XCTAssertTrue(service.start { _ in count += 1 })
        let delegate = session.delegate
        service.stop()
        XCTAssertEqual(session.stopped, 1)
        XCTAssertNil(session.delegate)
        _ = delegate?.perform(NSSelectorFromString("session:updatedFoundDevices:"), with: session,
                              with: [FakeDevice(name: "J Dog", id: "x")] as NSArray)
        await waitForMain()
        XCTAssertEqual(count, 0)
    }

    func testCallbackOfOldSessionIsIgnoredAfterRestart() async {
        let old = FakeSession()
        let fresh = FakeSession()
        var sessions = [old, fresh]
        let service = InstantHotspotService(sessionFactory: { sessions.removeFirst() })
        var seen: [[String]] = []
        XCTAssertTrue(service.start { seen.append($0.map(\.id)) })
        let oldDelegate = old.delegate
        service.stop()
        XCTAssertTrue(service.start { seen.append($0.map(\.id)) })
        XCTAssertEqual(fresh.started, 1)
        _ = oldDelegate?.perform(NSSelectorFromString("session:updatedFoundDevices:"), with: old,
                                 with: [FakeDevice(name: "Old", id: "old")] as NSArray)
        fresh.deliver([FakeDevice(name: "New", id: "new")])
        await waitForMain()
        XCTAssertEqual(seen, [["new"]])
    }

    func testSecondStartOnlyReplacesHandler() async {
        let session = FakeSession()
        let service = makeService(session)
        var first = 0, second = 0
        XCTAssertTrue(service.start { _ in first += 1 })
        XCTAssertTrue(service.start { _ in second += 1 })
        XCTAssertEqual(session.started, 1)
        session.deliver([FakeDevice(name: "J Dog", id: "x")])
        await waitForMain()
        XCTAssertEqual(first, 0)
        XCTAssertEqual(second, 1)
    }

    // MARK: Enable

    func testEnableUnknownDeviceIsGone() async {
        let (service, _) = await startedService(FakeSession())
        await expectError(.deviceGone) { try await service.enable(deviceID: "nope") }
    }

    func testEnableWithoutBrowsingIsUnavailable() async {
        let service = makeService(FakeSession())
        await expectError(.unavailable) { try await service.enable(deviceID: "dev-1") }
    }

    func testEnableSuccess() async throws {
        let session = FakeSession()
        let (service, _) = await startedService(session)
        let task = Task { try await service.enable(deviceID: "dev-1") }
        await waitForMain()
        XCTAssertEqual(session.blocks.count, 1)
        XCTAssertEqual(session.enabledDevices.count, 1)
        DispatchQueue.global().async { session.call(0, info: FakeInfo(name: "J Dog", password: "secret"), error: nil) }
        let credentials = try await task.value
        XCTAssertEqual(credentials.ssid, "J Dog")
        XCTAssertEqual(credentials.password, "secret")
    }

    func testEnableErrorOrMissingValuesFail() async {
        let cases: [(AnyObject?, AnyObject?)] = [
            (nil, NSError(domain: "x", code: 1)),
            (FakeInfo(name: "J Dog", password: "secret"), NSError(domain: "x", code: 2)),
            (nil, nil),
            (FakeInfo(name: "J Dog", password: ""), nil),
            (FakeInfo(name: "", password: "secret"), nil),
            (FakeInfo(name: "J Dog", password: nil), nil),
            (EmptyObject(), nil)
        ]
        for (info, error) in cases {
            let session = FakeSession()
            let (service, _) = await startedService(session)
            let task = Task { try await service.enable(deviceID: "dev-1") }
            await waitForMain()
            session.call(0, info: info, error: error)
            await expectError(.enableFailed) { try await task.value }
        }
    }

    func testHandlerCalledTwiceResumesOnce() async throws {
        let session = FakeSession()
        let (service, _) = await startedService(session)
        let task = Task { try await service.enable(deviceID: "dev-1") }
        await waitForMain()
        session.call(0, info: FakeInfo(name: "J Dog", password: "one"), error: nil)
        session.call(0, info: nil, error: NSError(domain: "x", code: 1))
        let credentials = try await task.value
        XCTAssertEqual(credentials.password, "one")
    }

    func testStopWhileWaitingThrowsCancelledAndLateHandlerIsHarmless() async {
        let session = FakeSession()
        let (service, _) = await startedService(session)
        let task = Task { try await service.enable(deviceID: "dev-1") }
        await waitForMain()
        service.stop()
        await expectError(.cancelled) { try await task.value }
        session.call(0, info: FakeInfo(name: "J Dog", password: "late"), error: nil)
        session.call(0, info: nil, error: nil)
    }

    func testTaskCancellationEndsWaitWithCancelled() async {
        let session = FakeSession()
        let (service, _) = await startedService(session)
        let task = Task { try await service.enable(deviceID: "dev-1") }
        await waitForMain()
        task.cancel()
        await expectError(.cancelled) { try await task.value }
        session.call(0, info: FakeInfo(name: "J Dog", password: "late"), error: nil)
    }

    func testAlreadyCancelledTaskNeverReachesSession() async {
        let session = FakeSession()
        let (service, _) = await startedService(session)
        let task = Task { () -> HotspotCredentials in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await service.enable(deviceID: "dev-1")
        }
        await expectError(.cancelled) { try await task.value }
        XCTAssertTrue(session.blocks.isEmpty)
    }

    func testRestartAfterStopWorks() async {
        let a = FakeSession(), b = FakeSession()
        var sessions = [a, b]
        let service = InstantHotspotService(sessionFactory: { sessions.removeFirst() })
        XCTAssertTrue(service.start { _ in })
        service.stop()
        XCTAssertTrue(service.start { _ in })
        XCTAssertEqual(b.started, 1)
    }

    // MARK: Join helper

    private func attempt(
        scans: [Int?], cancelAtCheck: Int? = nil, associateError: Bool = false,
        log: JoinLog
    ) -> HotspotJoinAttempt<Int> {
        var remaining = scans
        return HotspotJoinAttempt<Int>(
            scan: {
                log.events.append("scan")
                let next = remaining.removeFirst()
                if next == -1 { throw NSError(domain: "scan", code: 1) }
                return next
            },
            associate: { network in
                log.events.append("associate \(network)")
                if associateError { throw NSError(domain: "assoc", code: 1) }
            },
            wait: { _ in log.events.append("wait") },
            isCancelled: {
                log.checks += 1
                return cancelAtCheck.map { log.checks >= $0 } ?? false
            }
        )
    }

    final class JoinLog {
        var events: [String] = []
        var checks = 0
    }

    func testJoinFoundAtFirstAttempt() throws {
        let log = JoinLog()
        try attempt(scans: [7], log: log).run()
        XCTAssertEqual(log.events, ["scan", "associate 7"])
    }

    func testJoinFoundAtThirdAttemptAfterScanError() throws {
        let log = JoinLog()
        try attempt(scans: [nil, -1, 9], log: log).run()
        XCTAssertEqual(log.events, ["scan", "wait", "scan", "wait", "scan", "associate 9"])
    }

    func testJoinNeverFound() {
        let log = JoinLog()
        XCTAssertThrowsError(try attempt(scans: Array(repeating: nil, count: 10), log: log).run()) {
            XCTAssertEqual($0 as? InstantHotspotError, .networkNotFound)
        }
        XCTAssertEqual(log.events.filter { $0 == "scan" }.count, 10)
        XCTAssertEqual(log.events.filter { $0 == "wait" }.count, 9)
    }

    /// macOS answers from its cache until 10 s after the app's last live scan. Worst case: the panel
    /// scanned right before the join, so only a scan at 10 s or later sees the new hotspot.
    func testJoinOutlastsTheSystemScanThrottle() {
        var clock: TimeInterval = 0
        var associated = false
        let attempt = HotspotJoinAttempt<String>(
            scan: { clock >= 10 ? "hotspot" : nil },
            associate: { _ in associated = true },
            wait: { clock += $0 },
            isCancelled: { false }
        )
        XCTAssertNoThrow(try attempt.run())
        XCTAssertTrue(associated)
        XCTAssertLessThan(clock, 25, "must fit into the join limit")
    }

    func testJoinCancelBeforeScan() {
        let log = JoinLog()
        XCTAssertThrowsError(try attempt(scans: [5], cancelAtCheck: 1, log: log).run()) {
            XCTAssertEqual($0 as? InstantHotspotError, .cancelled)
        }
        XCTAssertTrue(log.events.isEmpty)
    }

    func testJoinCancelRightBeforeAssociateSkipsAssociate() {
        let log = JoinLog()
        // Check 1: before the scan. Check 2: right before associate.
        XCTAssertThrowsError(try attempt(scans: [5], cancelAtCheck: 2, log: log).run()) {
            XCTAssertEqual($0 as? InstantHotspotError, .cancelled)
        }
        XCTAssertEqual(log.events, ["scan"])
    }

    func testJoinCancelAfterWaitStopsBeforeNextScan() {
        let log = JoinLog()
        // Checks: 1 before scan, 2 after wait.
        XCTAssertThrowsError(try attempt(scans: [nil, 5], cancelAtCheck: 2, log: log).run()) {
            XCTAssertEqual($0 as? InstantHotspotError, .cancelled)
        }
        XCTAssertEqual(log.events, ["scan", "wait"])
    }

    func testJoinAssociateErrorIsJoinFailed() {
        let log = JoinLog()
        XCTAssertThrowsError(try attempt(scans: [5], associateError: true, log: log).run()) {
            XCTAssertEqual($0 as? InstantHotspotError, .joinFailed)
        }
        XCTAssertEqual(log.events, ["scan", "associate 5"])
    }

    func testCancelFlagEndsWaitQuickly() {
        let flag = HotspotJoinCancelFlag()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { flag.cancel() }
        let start = Date()
        flag.wait(30)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        XCTAssertTrue(flag.isCancelled)
        flag.wait(30)
    }
}
