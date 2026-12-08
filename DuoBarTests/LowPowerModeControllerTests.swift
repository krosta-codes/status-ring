import XCTest
@testable import DuoBar

private final class FakeRunner: LowPowerCommandRunning {
    var output = LowPowerRunOutput(exitCode: 0, stderr: "")
    var lastArguments: [String] = []
    var lastExecutable = ""
    func run(executable: String, arguments: [String], timeout: TimeInterval,
             completion: @escaping (LowPowerRunOutput) -> Void) {
        lastExecutable = executable
        lastArguments = arguments
        completion(output)
    }
}

@MainActor
final class LowPowerModeControllerTests: XCTestCase {
    func testCommandForOnAndOff() {
        XCTAssertEqual(LowPowerCommand.executable(), "/usr/bin/sudo")
        XCTAssertEqual(LowPowerCommand.arguments(target: true),
                       ["-n", "/usr/bin/pmset", "-a", "lowpowermode", "1"])
        XCTAssertEqual(LowPowerCommand.arguments(target: false),
                       ["-n", "/usr/bin/pmset", "-a", "lowpowermode", "0"])
    }

    func testClassification() {
        XCTAssertEqual(LowPowerCommandResult.classify(.init(exitCode: 0, stderr: "")), .success)
        XCTAssertEqual(LowPowerCommandResult.classify(.init(exitCode: 1, stderr: "sudo: a password is required\n")), .needsSetup)
        XCTAssertEqual(LowPowerCommandResult.classify(.init(exitCode: 1, stderr: "Sorry, user x is not allowed to execute")), .needsSetup)
        XCTAssertEqual(LowPowerCommandResult.classify(.init(exitCode: -1, stderr: "", timedOut: true)), .timeout)
        XCTAssertEqual(LowPowerCommandResult.classify(.init(exitCode: 2, stderr: "boom\n")), .failure(message: "boom"))
    }

    func testConfirmationViaNotification() async {
        let runner = FakeRunner()
        let center = NotificationCenter()
        var state = false
        let controller = LowPowerModeController(runner: runner, isEnabled: { state },
                                                notificationCenter: center, timeout: 5)
        let done = expectation(description: "confirmed")
        var outcome: LowPowerToggleOutcome?
        controller.toggle { outcome = $0; done.fulfill() }
        XCTAssertTrue(controller.isPending)
        XCTAssertEqual(runner.lastArguments.last, "1")
        // Wait until the controller observes (runner callback hops to main), then flip and notify.
        try? await Task.sleep(nanoseconds: 100_000_000)
        state = true
        center.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        await fulfillment(of: [done], timeout: 2)
        XCTAssertEqual(outcome, .confirmed)
        XCTAssertFalse(controller.isPending)
    }

    func testTimeoutWhenStateNeverChanges() async {
        let controller = LowPowerModeController(runner: FakeRunner(), isEnabled: { false },
                                                notificationCenter: NotificationCenter(), timeout: 0.2)
        let done = expectation(description: "timeout")
        var outcome: LowPowerToggleOutcome?
        controller.toggle { outcome = $0; done.fulfill() }
        await fulfillment(of: [done], timeout: 2)
        XCTAssertEqual(outcome, .timeout)
        XCTAssertFalse(controller.isPending)
    }

    func testNeedsSetupSurfaces() async {
        let runner = FakeRunner()
        runner.output = .init(exitCode: 1, stderr: "sudo: a password is required")
        let controller = LowPowerModeController(runner: runner, isEnabled: { false },
                                                notificationCenter: NotificationCenter(), timeout: 1)
        let done = expectation(description: "setup")
        var outcome: LowPowerToggleOutcome?
        controller.toggle { outcome = $0; done.fulfill() }
        await fulfillment(of: [done], timeout: 2)
        XCTAssertEqual(outcome, .needsSetup)
        XCTAssertFalse(controller.isPending)
    }
}
