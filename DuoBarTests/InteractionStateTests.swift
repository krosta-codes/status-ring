import XCTest
@testable import DuoBar

/// Rules of how the app reports: missing is not zero, failed and unknown are not success.
@MainActor
final class InteractionStateTests: XCTestCase {
    private func content(
        off: Bool = false, scanned: Bool = true, state: NearbyWiFiState = .idle,
        empty: Bool = true, authorization: SSIDAuthorizationState = .authorized
    ) -> NearbyWiFiContent {
        NearbyWiFiContent.resolve(wifiKnownOff: off, hasCurrentScan: scanned, state: state,
                                  isEmpty: empty, authorization: authorization)
    }

    func testNoNetworksIsOnlyClaimedAfterAScanWithAccess() {
        XCTAssertEqual(content(), .empty)
        XCTAssertEqual(content(scanned: false), .loading)
        XCTAssertEqual(content(authorization: .notDetermined), .noLocationAccess)
        XCTAssertEqual(content(state: .failure(message: "x")), .failure("x"))
        XCTAssertEqual(content(off: true), .off)
        XCTAssertEqual(content(empty: false), .list)
    }

    func testUnreadableStatsSayNotAvailableInsteadOfZero() {
        let broken = SystemStats(cpuPercent: nil, memoryUsedBytes: 0, memoryTotalBytes: 8, storageAvailableBytes: 0,
                                 storageTotalBytes: 0, isCPUUnreadable: true)
        for tile in [SystemStatTile.cpu, .memory, .storage] {
            XCTAssertEqual(SystemStatTileView.text(for: tile, stats: broken).value, localized("n/a"))
            XCTAssertEqual(SystemStatTileView.text(for: tile, stats: nil).value, "…")
        }
    }

    func testUnreadableVolumeAndBatteryLevelAreNamed() {
        let volume = VolumeStatusRow(volume: .unavailable, hasOutputDevice: true, playbackDeviceIdentifier: nil,
                                     onSetVolume: { _ in false }, onSetMuted: { _ in false })
        XCTAssertEqual(volume.stateText, localized("n/a"))

        let battery = BatteryStatus(percentage: nil, isCharging: false, isPluggedIn: false,
                                    isFullyCharged: false, isAvailable: true)
        XCTAssertEqual(BatteryStatusRow(battery: battery, showPercentage: true).trailingValue, localized("n/a"))
        XCTAssertEqual(DuoPersistentRingPresentation.battery(battery, colorCodingEnabled: false).opacity, 0.22)
    }

    func testBluetoothFailuresAndTimeoutsAreReported() {
        XCTAssertEqual(SystemStatusStore.bluetoothPowerError(nil), localized("No answer from Bluetooth"))
        XCTAssertNil(SystemStatusStore.bluetoothPowerError(.success(actualPowerState: true)))
        XCTAssertEqual(SystemStatusStore.bluetoothDeviceError(ok: false, wasConnected: true),
                       localized("Unable to Disconnect"))
        XCTAssertEqual(SystemStatusStore.bluetoothDeviceError(ok: nil, wasConnected: false),
                       localized("No answer from Bluetooth"))
        XCTAssertNil(SystemStatusStore.bluetoothDeviceError(ok: true, wasConnected: false))
    }

    func testBluetoothPanelDoesNotClaimNoDevicesWhileLoadingOrWithoutAccess() {
        func panel(denied: Bool, loading: Bool) -> String? {
            BluetoothPanelView(isAvailable: true, isPoweredOn: true, devices: [], pendingAddresses: [],
                               errorText: nil, onToggleDevice: { _ in }, onAppear: {}, onDisappear: {},
                               onBack: {}, onOpenSettings: {}, isAccessDenied: denied, isLoading: loading).emptyMessage
        }
        XCTAssertEqual(panel(denied: false, loading: true), localized("Loading…"))
        XCTAssertEqual(panel(denied: true, loading: false), localized("Bluetooth access is not allowed"))
        XCTAssertEqual(panel(denied: false, loading: false), localized("No paired devices"))
    }

    @available(macOS 14.2, *)
    func testAppVolumeThatIsNotInEffectIsFlagged() {
        let owned = AppAudioOwner.statusRing(targetUID: "out")
        XCTAssertTrue(AppAudioStore.isNotApplied(owner: owned, failed: true, denied: false))
        XCTAssertTrue(AppAudioStore.isNotApplied(owner: owned, failed: false, denied: true))
        XCTAssertFalse(AppAudioStore.isNotApplied(owner: .untouched, failed: true, denied: true))
        XCTAssertTrue(AppAudioStore.isMasterNotApplied(connected: true, hasEngine: false, failed: true))
        XCTAssertFalse(AppAudioStore.isMasterNotApplied(connected: false, hasEngine: false, failed: true))
    }

    func testResetOffersUndoWithTheOldSetting() {
        var row = AppAudioRow(id: "a", name: "A", icon: nil, isPlaying: true,
                              setting: AppAudioSetting(volume: 0.4), owner: .untouched)
        XCTAssertEqual(AppResetUndo.offer(for: row)?.setting, row.setting)
        row.setting = AppAudioSetting()
        XCTAssertNil(AppResetUndo.offer(for: row))
    }

    func testFailedUpdateStaysVisible() {
        XCTAssertEqual(UpdateService.phase(afterExit: 1), .failed)
        XCTAssertEqual(UpdateService.footerTitle(tag: "v9", phase: .failed), localized("Update failed"))
        XCTAssertEqual(UpdateService.footerTitle(tag: "v9", phase: .idle), localized("Update to %@…", "v9"))
    }

    func testMotionIsOffUnderReduceMotionAndLowPower() {
        XCTAssertTrue(PopoverMotion.isReduced(reduceMotion: true, lowPower: false))
        XCTAssertTrue(PopoverMotion.isReduced(reduceMotion: false, lowPower: true))
        XCTAssertFalse(PopoverMotion.isReduced(reduceMotion: false, lowPower: false))
    }
}
