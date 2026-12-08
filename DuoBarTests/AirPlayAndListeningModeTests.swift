import SwiftUI
import XCTest
@testable import DuoBar

private struct FakeTree: MenuExtrasTreeProvider {
    var roots: [String: MenuExtraNode]
    func extrasRoot(hostBundleID: String) -> MenuExtraNode? { roots[hostBundleID] }
}

final class AirPlayMenuOpenerTests: XCTestCase {
    private var pressed = 0

    private func tree(withSound: Bool, pressResult: Bool = true) -> MenuExtraNode {
        var items = [
            MenuExtraNode(identifier: "com.apple.menuextra.controlcenter"),
            MenuExtraNode(identifier: "com.apple.menuextra.clock"),
        ]
        if withSound {
            items.append(MenuExtraNode(identifier: AirPlayMenuOpener.soundIdentifier) { [self] in
                pressed += 1
                return pressResult
            })
        }
        return MenuExtraNode(identifier: nil, children: [MenuExtraNode(identifier: nil, children: items)])
    }

    func testFindsSoundItemNestedInGroup() {
        XCTAssertNotNil(AirPlayMenuOpener.findSoundItem(in: tree(withSound: true)))
        XCTAssertNil(AirPlayMenuOpener.findSoundItem(in: tree(withSound: false)))
    }

    func testPressesSoundItemWhenTrustedAndPresent() {
        var settings = 0
        let out = AirPlayMenuOpener.open(
            trusted: true,
            provider: FakeTree(roots: ["com.apple.MenuBarAgent": tree(withSound: true)]),
            openSoundSettings: { settings += 1 })
        XCTAssertEqual(out, .pressedSoundMenu)
        XCTAssertEqual(pressed, 1)
        XCTAssertEqual(settings, 0)
    }

    func testFallsBackToControlCenterHost() {
        let out = AirPlayMenuOpener.open(
            trusted: true,
            provider: FakeTree(roots: ["com.apple.controlcenter": tree(withSound: true)]),
            openSoundSettings: {})
        XCTAssertEqual(out, .pressedSoundMenu)
    }

    func testOpensSettingsWithoutSoundItem() {
        var settings = 0
        let out = AirPlayMenuOpener.open(
            trusted: true,
            provider: FakeTree(roots: ["com.apple.MenuBarAgent": tree(withSound: false)]),
            openSoundSettings: { settings += 1 })
        XCTAssertEqual(out, .openedSoundSettings)
        XCTAssertEqual(settings, 1)
        XCTAssertEqual(pressed, 0)
    }

    func testOpensSettingsWhenPressFails() {
        var settings = 0
        let out = AirPlayMenuOpener.open(
            trusted: true,
            provider: FakeTree(roots: ["com.apple.MenuBarAgent": tree(withSound: true, pressResult: false)]),
            openSoundSettings: { settings += 1 })
        XCTAssertEqual(out, .openedSoundSettings)
        XCTAssertEqual(settings, 1)
    }

    func testUntrustedNeverReadsTree() {
        final class Spy: MenuExtrasTreeProvider {
            var calls = 0
            func extrasRoot(hostBundleID: String) -> MenuExtraNode? { calls += 1; return nil }
        }
        let spy = Spy()
        var settings = 0
        let out = AirPlayMenuOpener.open(trusted: false, provider: spy, openSoundSettings: { settings += 1 })
        XCTAssertEqual(out, .openedSoundSettings)
        XCTAssertEqual(spy.calls, 0)
        XCTAssertEqual(settings, 1)
    }
}

private final class FakeBackend: ListeningModeBackend {
    var defaultDevice: UInt32 = 10
    var props: [UInt32: [UInt32: UInt32]] = [:]
    var failWrites = false
    var writes: [(UInt32, UInt32)] = []
    private final class Tok { let id: Int; init(_ i: Int) { id = i } }
    var modeHandlers: [Int: (UInt32, () -> Void)] = [:]
    var defaultHandlers: [Int: () -> Void] = [:]
    private var next = 0

    func defaultOutputDevice() -> UInt32 { defaultDevice }
    func hasProperty(_ d: UInt32, _ s: UInt32) -> Bool { props[d]?[s] != nil }
    func read(_ d: UInt32, _ s: UInt32) -> UInt32? { props[d]?[s] }
    func write(_ d: UInt32, _ s: UInt32, _ v: UInt32) -> Bool {
        writes.append((d, v))
        if failWrites { return false }
        props[d]?[s] = v
        return true
    }
    func addListener(_ d: UInt32, _ s: UInt32, _ h: @escaping () -> Void) -> AnyObject? {
        next += 1; modeHandlers[next] = (d, h); return Tok(next)
    }
    func addDefaultOutputListener(_ h: @escaping () -> Void) -> AnyObject? {
        next += 1; defaultHandlers[next] = h; return Tok(next)
    }
    func removeListener(_ token: AnyObject) {
        guard let t = token as? Tok else { return }
        modeHandlers[t.id] = nil
        defaultHandlers[t.id] = nil
    }
    func fireMode() { modeHandlers.values.forEach { $0.1() } }
    func fireDefault() { defaultHandlers.values.forEach { $0() } }

    static let L = ListeningModeSelector.current, M = ListeningModeSelector.supportMask
    func airPods(_ id: UInt32, mask: UInt32 = 0x7, mode: UInt32 = 3) {
        props[id] = [FakeBackend.L: mode, FakeBackend.M: mask]
    }
}

final class AirPodsListeningModeTests: XCTestCase {
    func testMaskToModesInMenuOrder() {
        XCTAssertEqual(ListeningMode.supported(mask: 0x7), [.off, .transparency, .adaptive, .noiseCancellation])
        XCTAssertEqual(ListeningMode.supported(mask: 0x0), [.off])
        XCTAssertEqual(ListeningMode.supported(mask: 0x3), [.off, .transparency, .noiseCancellation])
        XCTAssertEqual(ListeningMode.supported(mask: 0x4), [.off, .adaptive])
    }

    func testRawValueMapping() {
        XCTAssertEqual(ListeningMode(rawValue: 1), .off)
        XCTAssertEqual(ListeningMode(rawValue: 2), .noiseCancellation)
        XCTAssertEqual(ListeningMode(rawValue: 3), .transparency)
        XCTAssertEqual(ListeningMode(rawValue: 4), .adaptive)
        XCTAssertNil(ListeningMode(rawValue: 0))
        XCTAssertNil(ListeningMode(rawValue: 5))
        XCTAssertEqual(ListeningModeSelector.current, 0x6C73746D)
        XCTAssertEqual(ListeningModeSelector.supportMask, 0x6C736D73)
    }

    func testUnsupportedDeviceShowsNothing() {
        let fake = FakeBackend()
        fake.props[10] = [:]
        let service = AirPodsListeningModeService(backend: fake)
        service.start()
        XCTAssertFalse(service.isSupported)
        XCTAssertNil(service.currentMode)
        XCTAssertTrue(fake.modeHandlers.isEmpty)
        XCTAssertEqual(fake.defaultHandlers.count, 1)
    }

    func testSupportedReadsModesAndCurrent() {
        let fake = FakeBackend()
        fake.airPods(10, mask: 0x3, mode: 2)
        let service = AirPodsListeningModeService(backend: fake)
        service.start()
        XCTAssertEqual(service.supportedModes, [.off, .transparency, .noiseCancellation])
        XCTAssertEqual(service.currentMode, .noiseCancellation)
    }

    func testSelectWritesAndReadsBack() {
        let fake = FakeBackend()
        fake.airPods(10)
        let service = AirPodsListeningModeService(backend: fake)
        service.start()
        XCTAssertTrue(service.select(.adaptive))
        XCTAssertEqual(fake.writes.last?.1, 4)
        XCTAssertEqual(service.currentMode, .adaptive)
    }

    func testFailedWriteKeepsDeviceValue() {
        let fake = FakeBackend()
        fake.airPods(10, mode: 3)
        fake.failWrites = true
        let service = AirPodsListeningModeService(backend: fake)
        service.start()
        XCTAssertFalse(service.select(.off))
        XCTAssertEqual(service.currentMode, .transparency)
    }

    func testUnsupportedModeIsNotWritten() {
        let fake = FakeBackend()
        fake.airPods(10, mask: 0x2)
        let service = AirPodsListeningModeService(backend: fake)
        service.start()
        XCTAssertFalse(service.select(.adaptive))
        XCTAssertTrue(fake.writes.isEmpty)
    }

    func testExternalChangeFollowsViaListener() {
        let fake = FakeBackend()
        fake.airPods(10, mode: 3)
        let service = AirPodsListeningModeService(backend: fake)
        service.start()
        fake.props[10]?[FakeBackend.L] = 1
        fake.fireMode()
        XCTAssertEqual(service.currentMode, .off)
    }

    func testListenerRegisteredOnlyBetweenStartAndStop() {
        let fake = FakeBackend()
        fake.airPods(10)
        let service = AirPodsListeningModeService(backend: fake)
        XCTAssertTrue(fake.modeHandlers.isEmpty && fake.defaultHandlers.isEmpty)
        service.start()
        service.start()
        XCTAssertEqual(fake.modeHandlers.count, 1)
        XCTAssertEqual(fake.defaultHandlers.count, 1)
        service.stop()
        XCTAssertTrue(fake.modeHandlers.isEmpty)
        XCTAssertTrue(fake.defaultHandlers.isEmpty)
    }

    func testReRegistersWhenDefaultOutputChanges() {
        let fake = FakeBackend()
        fake.airPods(10)
        fake.props[20] = [:]
        let service = AirPodsListeningModeService(backend: fake)
        service.start()
        XCTAssertTrue(service.isSupported)
        fake.defaultDevice = 20
        fake.fireDefault()
        XCTAssertFalse(service.isSupported)
        XCTAssertTrue(fake.modeHandlers.isEmpty)
        fake.airPods(30, mask: 0x4, mode: 4)
        fake.defaultDevice = 30
        fake.fireDefault()
        XCTAssertEqual(service.supportedModes, [.off, .adaptive])
        XCTAssertEqual(fake.modeHandlers.count, 1)
        XCTAssertEqual(fake.modeHandlers.values.first?.0, 30)
    }
}

@MainActor
final class AudioOutputPanelAirPlayFooterTests: XCTestCase {
    private func panel(onAirPlay: (() -> Void)?) -> NSHostingView<AnyView> {
        let devices = (0..<8).map {
            AudioDeviceStatus(uid: "d\($0)", name: "Device \($0)", transport: .other, isAlive: true)
        }
        let view = AudioDevicePanelView(
            title: "Audio Output", devices: devices, selectedUID: "d0", emptyText: "", failureText: "",
            symbol: { _ in "speaker.wave.2" }, onSelect: { _ in true }, onBack: {}, onOpenSettings: {},
            showsListeningMode: true, onAirPlay: onAirPlay
        )
        .padding(14).frame(width: 312, height: 420)
        let host = NSHostingView(rootView: AnyView(view))
        host.frame = NSRect(x: 0, y: 0, width: 312, height: 420)
        host.layoutSubtreeIfNeeded()
        return host
    }

    func testFooterOrderAndRender() throws {
        XCTAssertEqual(AudioDevicePanelView.footerItems(hasAirPlay: true), [.airPlay, .soundSettings])
        XCTAssertEqual(AudioDevicePanelView.footerItems(hasAirPlay: false), [.soundSettings])
        for callback in [{} as (() -> Void)?, nil] {
            let host = panel(onAirPlay: callback)
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            let name = callback == nil ? "StatusRing-Output-NoAirPlay.png" : "StatusRing-Output-AirPlayFooter.png"
            try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent(name), options: .atomic)
            XCTAssertGreaterThan(png.count, 1_000)
        }
    }
}
