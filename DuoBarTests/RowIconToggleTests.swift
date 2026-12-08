import AppKit
import SwiftUI
import XCTest
@testable import DuoBar

final class RowIconToggleTests: XCTestCase {
    func testBadgeCallsIconToggleNotActivate() {
        var toggled = 0, activated = 0
        let routing = RowTapRouting(onActivate: { activated += 1 }, onIconToggle: { toggled += 1 })
        XCTAssertTrue(routing.hasSeparateBadge)
        routing.tapBadge()
        XCTAssertEqual(toggled, 1)
        XCTAssertEqual(activated, 0)
    }

    func testRowCallsActivateNotIconToggle() {
        var toggled = 0, activated = 0
        let routing = RowTapRouting(onActivate: { activated += 1 }, onIconToggle: { toggled += 1 })
        routing.tapRow()
        XCTAssertEqual(activated, 1)
        XCTAssertEqual(toggled, 0)
    }

    func testWithoutIconToggleThereIsNoSeparateBadge() {
        var activated = 0
        let routing = RowTapRouting(onActivate: { activated += 1 }, onIconToggle: nil)
        XCTAssertFalse(routing.hasSeparateBadge)
        routing.tapBadge()
        XCTAssertEqual(activated, 0)
    }

    func testStatusRowRoutingFollowsItsClosures() {
        var toggled = 0, activated = 0
        let row = StatusRow(
            symbol: "wifi", title: "Network", detail: "Home", stateText: "On", tint: .primary,
            onActivate: { activated += 1 },
            onIconToggle: { toggled += 1 }
        )
        row.routing.tapBadge()
        row.routing.tapRow()
        XCTAssertEqual(toggled, 1)
        XCTAssertEqual(activated, 1)

        let plain = StatusRow(symbol: "wifi", title: "Network", detail: "Home", stateText: "On", tint: .primary)
        XCTAssertFalse(plain.routing.hasSeparateBadge)
    }

    @MainActor
    func testRenderStatusRowVariantsFitPopoverWidth() throws {
        let long = "A-very-long-network-name-that-must-truncate-cleanly"
        let plain = StatusRow(
            symbol: "wifi", title: localized("Network"), detail: long,
            stateText: localized("Connected"), tint: .primary,
            accessory: .disclosure, onActivate: {}
        )
        let toggle = StatusRow(
            symbol: "wifi", title: localized("Network"), detail: long,
            stateText: localized("Connected"), tint: .primary, isIconActive: true,
            accessory: .disclosure, onActivate: {}, onIconToggle: {}, iconToggleLabel: "Wi-Fi"
        )
        let toggleNoRowAction = StatusRow(
            symbol: "bluetooth", title: localized("Bluetooth"), detail: long,
            stateText: localized("Off"), tint: .primary, onIconToggle: {}
        )
        let battery = BatteryStatusRow(
            battery: BatteryStatus(percentage: 80, isCharging: false, isPluggedIn: false, isFullyCharged: false, isAvailable: true),
            showPercentage: true, showsDisclosure: true,
            onToggle: {}, isIconActive: true, onActivate: {}
        )
        let view = VStack(spacing: 8) { plain; toggle; toggleNoRowAction; battery }
            .padding(12)
            .frame(width: 304)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, .dark)

        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: .darkAqua)
        XCTAssertLessThanOrEqual(host.fittingSize.width, 304.5)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("RowIconToggle.png"), options: .atomic)
    }
}
