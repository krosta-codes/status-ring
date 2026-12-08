import XCTest
@testable import DuoBar

final class BluetoothControlTests: XCTestCase {
    private final class FakePower: BluetoothPowerControlling {
        var state: Bool?
        var accepts = true
        var applyAfterReads: Int?   // nil = never applies
        private var pending: Bool?
        private var reads = 0
        init(state: Bool?) { self.state = state }
        func currentPowerState() -> Bool? {
            reads += 1
            if let pending, let after = applyAfterReads, reads > after { state = pending; self.pending = nil }
            return state
        }
        func setPower(_ enabled: Bool) -> Bool {
            guard accepts else { return false }
            pending = enabled
            if applyAfterReads == 0 { state = enabled; pending = nil }
            return true
        }
    }

    private func coordinator(_ fake: FakePower) -> BluetoothPowerControlCoordinator {
        BluetoothPowerControlCoordinator(controller: fake, timeout: 1, pollInterval: 0.25, sleep: { _ in })
    }

    func testPowerSuccessImmediately() {
        let fake = FakePower(state: false); fake.applyAfterReads = 0
        XCTAssertEqual(coordinator(fake).setPower(true), .success(actualPowerState: true))
    }

    func testPowerSuccessAfterShortWait() {
        let fake = FakePower(state: false); fake.applyAfterReads = 3
        XCTAssertEqual(coordinator(fake).setPower(true), .success(actualPowerState: true))
    }

    func testPowerMismatchAfterTimeout() {
        let fake = FakePower(state: true)
        XCTAssertEqual(
            coordinator(fake).setPower(false),
            .failure(actualPowerState: true, message: BluetoothPowerControlCoordinator.stateDidNotUpdateMessage)
        )
    }

    func testPowerUnavailableWhenStateUnreadable() {
        XCTAssertEqual(coordinator(FakePower(state: nil)).setPower(true), .unavailable)
    }

    func testPowerRejectedRequest() {
        let fake = FakePower(state: true); fake.accepts = false
        XCTAssertEqual(
            coordinator(fake).setPower(false),
            .failure(actualPowerState: true, message: BluetoothPowerControlCoordinator.requestRejectedMessage)
        )
    }

    func testDeviceListDedupesSortsConnectedFirst() {
        let list = BluetoothDeviceList.arrange([
            BluetoothDeviceSummary(address: "AA-BB", name: "Zeta", isConnected: false),
            BluetoothDeviceSummary(address: "11-22", name: "Krosta Flex 2", isConnected: false),
            BluetoothDeviceSummary(address: "11:22", name: "Krosta Flex 2", isConnected: true),
            BluetoothDeviceSummary(address: "CC-DD", name: "alpha", isConnected: false),
            BluetoothDeviceSummary(address: "EE-FF", name: "Mouse", isConnected: true),
            BluetoothDeviceSummary(address: "", name: "Broken", isConnected: true)
        ])
        XCTAssertEqual(list.map(\.name), ["Krosta Flex 2", "Mouse", "alpha", "Zeta"])
        XCTAssertTrue(list[0].isConnected)
    }

    func testCoalescerCollapsesBurstIntoOneRefresh() {
        var coalescer = BluetoothRefreshCoalescer(delay: 0.5)
        XCTAssertEqual(coalescer.request(), .schedule(after: 0.5))
        XCTAssertEqual(coalescer.request(), .ignore)
        XCTAssertEqual(coalescer.request(), .ignore)
        coalescer.fired()
        XCTAssertEqual(coalescer.request(), .schedule(after: 0.5))
    }

    func testBluetoothStatusDefaultsToNoDevices() {
        let status = BluetoothStatus(isAvailable: true, isPoweredOn: true)
        XCTAssertTrue(status.connectedDevices.isEmpty)
    }
}
