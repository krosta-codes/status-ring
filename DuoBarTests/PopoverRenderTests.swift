import AppKit
import SwiftUI
import XCTest
@testable import DuoBar

final class PopoverRenderTests: XCTestCase {
    func testBatteryPopoverTrailingPercentageFollowsLivePreference() {
        let plugged = BatteryStatusRow(
            battery: BatteryStatus(percentage: 96, isCharging: false, isPluggedIn: true, isFullyCharged: false, isAvailable: true),
            showPercentage: true
        )
        XCTAssertEqual(plugged.trailingValue, localized("%d%%", 96))
        XCTAssertEqual(plugged.detail, localized("Charging On Hold"))

        let unplugged = BatteryStatusRow(
            battery: BatteryStatus(percentage: 96, isCharging: false, isPluggedIn: false, isFullyCharged: false, isAvailable: true),
            showPercentage: true
        )
        XCTAssertEqual(unplugged.trailingValue, localized("%d%%", 96))
        XCTAssertEqual(unplugged.detail, localized("Using battery power"))

        let hidden = BatteryStatusRow(
            battery: BatteryStatus(percentage: 96, isCharging: false, isPluggedIn: true, isFullyCharged: false, isAvailable: true),
            showPercentage: false
        )
        XCTAssertNil(hidden.trailingValue)
    }

    func testAuthoritativeFullBatteryUsesFullDetailAndNeverShowsChargingBoltSymbol() {
        let row = BatteryStatusRow(
            battery: BatteryStatus(percentage: 100, isCharging: true, isPluggedIn: true, isFullyCharged: true, isAvailable: true),
            showPercentage: true
        )

        XCTAssertEqual(row.detail, localized("Fully charged"))
        XCTAssertEqual(row.symbol, "battery.100percent")
    }

    @MainActor
    func testRenderActualBatteryStatusRowWithTrailingPercentage() throws {
        let view = BatteryStatusRow(
            battery: BatteryStatus(percentage: 96, isCharging: false, isPluggedIn: true, isFullyCharged: false, isAvailable: true),
            showPercentage: true
        )
        .frame(width: 280)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, .dark)

        try writePNG(view, named: "DuoBar-Battery-Row-96.png")
    }

    @MainActor
    func testRenderFinalPopover() throws {
        let store = SystemStatusStore(startServices: false)
        store.applyDebugBatteryLevel(.full)
        store.applyDebugNetworkState(.strong)
        store.applyDebugAudioDeviceState(.builtIn)
        store.applyDebugVolumeState(.fiftyOne)

        let view = StatusPopoverView(statusStore: store, onClose: {})
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, .dark)

        try writePNG(view, named: "DuoBar-1.0-Popover.png")
    }

    @MainActor
    func testRenderNativeMenuBarScaleComparison() throws {
        let status = DebugAudioDeviceState.builtIn.status
        let systemStatus = SystemStatus(
            battery: BatteryStatus(percentage: 75, isCharging: false, isPluggedIn: false, isFullyCharged: false, isAvailable: true),
            network: DebugNetworkState.strong.status,
            audio: status,
            bluetooth: .unavailable
        )

        let view = HStack(spacing: 11) {
            Image(systemName: "wifi")
            Image(systemName: "speaker.wave.2.fill")
            DuoGlyphView(status: systemStatus, animationsEnabled: false)
            Image(systemName: "battery.75percent")
        }
        .font(.system(size: 13, weight: .semibold))
        .symbolRenderingMode(.monochrome)
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Color.black)

        try writePNG(view, named: "DuoBar-1.0-MenuBar-Comparison.png")
    }

    @MainActor
    func testRenderLongLocalizedPopoverLabelsWithoutCollision() throws {
        let longNetwork = StatusRow(
            symbol: "wifi",
            title: localized("Network"),
            detail: "A-very-long-network-name-that-must-truncate-cleanly",
            stateText: localized("Connected"),
            tint: .primary,
            trailing: AnyView(
                Toggle(localized("Wi-Fi power"), isOn: .constant(true))
                    .labelsHidden()
                    .toggleStyle(.switch)
            )
        )
        let longAudio = StatusRow(
            symbol: "speaker.wave.2",
            title: localized("Audio Output"),
            detail: "Bluetooth Headphones — A Very Long Device Name",
            stateText: localized("Bluetooth"),
            tint: .primary
        )
        let view = VStack(spacing: 8) {
            longNetwork
            VolumeStatusRow(
                volume: OutputVolumeStatus(level: 0.5, isMuted: false, isSettable: false),
                hasOutputDevice: true,
                playbackDeviceIdentifier: nil,
                onSetVolume: { _ in true },
                onSetMuted: { _ in true }
            )
            longAudio
        }
        .padding(12)
        .frame(width: 304)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, .dark)

        try writePNG(view, named: "DuoBar-Popover-Long-Labels.png")
    }

    @available(macOS 14.2, *)
    @MainActor
    func testRenderAppVolumeMasterHeaderAndRows() throws {
        let speakers = (uid: "BuiltInSpeakerDevice", name: "MacBook Air Speakers")
        let blackHole = (uid: "BlackHole2ch_UID", name: "BlackHole 2ch")
        let outputs = [speakers, blackHole]
        func row(_ id: String, _ name: String, uid: String? = nil, volume: Double = 1) -> AppAudioRow {
            AppAudioRow(id: id, name: name, icon: nil, isPlaying: true,
                        setting: AppAudioSetting(volume: volume, outputUID: uid),
                        owner: .untouched)
        }
        func panel(master: String?, connected: Bool, apps: [AppAudioRow]) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                AllAppsHeaderView(master: master, masterConnected: connected, outputs: outputs, onSelect: { _ in })
                VStack(spacing: 2) {
                    ForEach(apps) { app in
                        AppVolumeRowView(
                            app: app,
                            route: AppAudioOwnership.routeLabel(
                                setting: app.setting,
                                master: master,
                                outputs: outputs,
                                deviceExists: { uid in outputs.contains { $0.uid == uid } }
                            ),
                            outputs: outputs,
                            onMute: { _ in }, onVolume: { _ in }, onOutput: { _ in }, onReset: {}
                        )
                    }
                }
            }
            .padding(10)
            .frame(width: 300)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        let apps = [
            row("net.whatsapp.WhatsApp", "WhatsApp", uid: speakers.uid, volume: 0.8),
            row("com.apple.Music", "Music", volume: 0.6),
            row("com.example.Gone", "Old Interface Player", uid: "GoneUID_USB"),
        ]
        let cases: [(String, String?, Bool)] = [("master-off", nil, false), ("master-on", blackHole.uid, true), ("master-missing", "UnpluggedUID", false)]
        for (name, master, connected) in cases {
            for dark in [false, true] {
                let view = panel(master: master, connected: connected, apps: apps)
                    .environment(\.colorScheme, dark ? .dark : .light)
                try writePNG(view, named: "AppVolume-\(name)-\(dark ? "dark" : "light").png", dark: dark, inRenders: true)
            }
        }
    }

    @MainActor
    private func writePNG<Content: View>(_ content: Content, named name: String, dark: Bool = true, inRenders: Bool = false) throws {
        let hostingView = NSHostingView(rootView: content)
        hostingView.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        hostingView.frame = NSRect(origin: .zero, size: hostingView.fittingSize)
        hostingView.layoutSubtreeIfNeeded()
        let representation = try XCTUnwrap(hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds))
        hostingView.cacheDisplay(in: hostingView.bounds, to: representation)
        let png = try XCTUnwrap(representation.representation(using: .png, properties: [:]))
        var directory = FileManager.default.temporaryDirectory
        if inRenders {
            // <repo>/DuoBarTests/PopoverRenderTests.swift -> <repo>/build/renders
            directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("build/renders", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try png.write(to: directory.appendingPathComponent(name), options: .atomic)
        XCTAssertGreaterThan(png.count, 1_000)
    }
}
