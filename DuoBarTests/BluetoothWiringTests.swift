import SwiftUI
import XCTest
@testable import DuoBar

final class BluetoothWiringTests: XCTestCase {
    // MARK: D1 badge routing

    func testNetworkBadgeTapTogglesWiFiPowerAndNotTheDetail() throws {
        var powerCalls: [Bool] = []
        var detailCalls = 0
        let actions = NetworkRowActions(
            wifiPowerState: true,
            setWiFiPower: { powerCalls.append($0) },
            showDetail: { detailCalls += 1 }
        )

        try XCTUnwrap(actions.onIconToggle)()
        XCTAssertEqual(powerCalls, [false])
        XCTAssertEqual(detailCalls, 0)

        actions.onActivate()
        XCTAssertEqual(powerCalls, [false])
        XCTAssertEqual(detailCalls, 1)
    }

    func testNetworkBadgeTurnsWiFiOnWhenOff() throws {
        var powerCalls: [Bool] = []
        let actions = NetworkRowActions(wifiPowerState: false, setWiFiPower: { powerCalls.append($0) }, showDetail: {})
        try XCTUnwrap(actions.onIconToggle)()
        XCTAssertEqual(powerCalls, [true])
    }

    func testNetworkBadgeIsPassiveWithoutKnownPowerState() {
        let actions = NetworkRowActions(wifiPowerState: nil, setWiFiPower: { _ in }, showDetail: {})
        XCTAssertNil(actions.onIconToggle)
    }

    // MARK: D5 module order

    private func withSavedOrder(_ stored: [String]?, _ body: () -> Void) {
        let defaults = UserDefaults.standard
        let key = PreferenceKeys.moduleOrder
        let previous = defaults.object(forKey: key)
        defer {
            if let previous { defaults.set(previous, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
        if let stored { defaults.set(stored, forKey: key) } else { defaults.removeObject(forKey: key) }
        body()
    }

    func testSavedOrderWithoutBluetoothGetsItAppended() {
        let saved = ["audioInput", "network", "battery", "volume", "systemStats", "audioOutput"]
        withSavedOrder(saved) {
            let order = PopoverModule.storedOrder()
            XCTAssertEqual(order.map(\.rawValue), saved + ["bluetooth"])
        }
    }

    func testFreshInstallContainsBluetoothOnce() {
        withSavedOrder(nil) {
            let order = PopoverModule.storedOrder()
            XCTAssertEqual(order.filter { $0 == .bluetooth }.count, 1)
            XCTAssertEqual(order.count, PopoverModule.allCases.count)
        }
    }

    // MARK: Rows and panel render

    @MainActor
    private func render<Content: View>(_ content: Content, named name: String) throws {
        let hosting = NSHostingView(rootView: content.environment(\.colorScheme, .dark))
        hosting.appearance = NSAppearance(named: .darkAqua)
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent(name), options: .atomic)
        XCTAssertGreaterThan(png.count, 1_000)
        XCTAssertGreaterThan(hosting.bounds.width, 100)
    }

    @MainActor
    func testRenderBluetoothRowAndPanel() throws {
        let row = StatusRow(
            symbol: "dot.radiowaves.left.and.right",
            title: localized("Bluetooth"),
            detail: "Jurek’s AirPods Pro, Magic Keyboard",
            stateText: localized("On"),
            tint: .primary,
            isIconActive: true,
            accessory: .disclosure,
            onActivate: {},
            onIconToggle: {},
            isIconPending: true
        )
        .frame(width: 284)
        try render(row, named: "StatusRing-Bluetooth-Row.png")

        let devices = [
            BluetoothDeviceSummary(address: "aa-01", name: "Jurek’s AirPods Pro", isConnected: true, isAudio: true),
            BluetoothDeviceSummary(address: "aa-02", name: "Magic Keyboard", isConnected: false),
        ]
        let panel = BluetoothPanelView(
            isAvailable: true, isPoweredOn: true, devices: devices,
            pendingAddresses: ["aa-02"], errorText: nil,
            onToggleDevice: { _ in }, onAppear: {}, onDisappear: {}, onBack: {}, onOpenSettings: {}
        )
        .padding(14).frame(width: 312, height: 300)
        try render(panel, named: "StatusRing-Bluetooth-Panel.png")
    }

    @MainActor
    func testPanelEmptyMessages() {
        func panel(available: Bool, on: Bool, devices: [BluetoothDeviceSummary]) -> BluetoothPanelView {
            BluetoothPanelView(
                isAvailable: available, isPoweredOn: on, devices: devices, pendingAddresses: [], errorText: nil,
                onToggleDevice: { _ in }, onAppear: {}, onDisappear: {}, onBack: {}, onOpenSettings: {}
            )
        }
        let one = [BluetoothDeviceSummary(address: "a", name: "X", isConnected: false)]
        XCTAssertEqual(panel(available: true, on: false, devices: one).emptyMessage, localized("Bluetooth is off"))
        XCTAssertEqual(panel(available: true, on: true, devices: []).emptyMessage, localized("No paired devices"))
        XCTAssertNil(panel(available: true, on: true, devices: one).emptyMessage)
    }

    @MainActor
    func testRenderBatteryRowPendingAndHint() throws {
        let battery = BatteryStatus(percentage: 80, isCharging: false, isPluggedIn: true, isFullyCharged: false,
                                    isAvailable: true, isLowPowerModeEnabled: true)
        let row = BatteryStatusRow(
            battery: battery, showPercentage: true, showsDisclosure: true,
            onToggle: {}, isIconActive: true, onActivate: {},
            isTogglePending: true, hintText: localized("Set up the Low Power toggle: see README")
        )
        .frame(width: 284)
        try render(row, named: "StatusRing-Battery-Row-Hint.png")
        XCTAssertEqual(BatteryStatusRow(battery: battery, showPercentage: true).detail, localized("Low Power Mode"))
    }
}
