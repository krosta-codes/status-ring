# Status Ring

macOS menu bar glyph (battery ring, network, volume) with popover, CPU/memory tiles and per-app volume. Fork of DuoBar by Mike Li (MIT). Details: `README.md`.

Class: public · Mac · AI: no · rung 2

## File map

- `DuoBar/App/`: app delegate, `SettingsView.swift`, single-instance lock.
- `DuoBar/MenuBar/`: menu bar controller, glyph view, popover (`StatusPopoverView.swift`).
- `DuoBar/Models/`: pure state and presentation logic (ring, battery, `AppAudio*`, performance decision); most unit tests target these.
- `DuoBar/Services/`: system access (battery, Wi-Fi, Bluetooth, audio taps `AppTapEngine.swift` / `MasterTapEngine.swift`, `UpdateService.swift`, `TascamHandoffMonitor.swift`). Control Center parity (2.3.0): `BluetoothPowerController.swift`, `BluetoothDeviceService.swift`, `LowPowerModeController.swift`, `AirPodsListeningModeService.swift`, `AirPlayMenuOpener.swift`. Instant Hotspot (2.4.0): `InstantHotspotService.swift` (private Sharing.framework), join in `NearbyWiFiService.swift`, controller and rows in `Models/InstantHotspot.swift`.
- `DuoBar/UI/`: SwiftUI panels and rows (`AppVolumePanelView.swift`, `AudioOutputRow.swift` with Listening Mode and the AirPlay footer, `BluetoothPanelView.swift`, `BatteryStatusRow.swift`, `StatusRow.swift`: icon badge is its own button when `onIconToggle` is set).
- `DuoBarTests/`: XCTest suite. `DuoBar.xcodeproj/`: used by `run-tests.sh`.
- `build-local.sh`: swiftc build (no Xcode) into `build.noindex/StatusRing.app`; `install.sh`, `update.sh`.
- `assets/`: precompiled asset catalog and icon. `plans/`, `research/prior-art.md`, `docs/`, `tools/performance-ring/`.

## Traps

- Source folders and the project stay named `DuoBar` on purpose: renaming makes merging upstream fixes harder.
- The app is built without Xcode: the asset catalog is precompiled in `assets/`. Change the icon there, not in `DuoBar/Assets.xcassets`.
- `build-local.sh` picks the newest 26.x SDK because the macOS 27 SDK needs Xcode's SwiftUI macros. Override with `SDK=/path/to/MacOSX.sdk`.
- `build-local.sh` without `--no-install` installs to `/Applications` and restarts the app. Use `--no-install` to test.
- Keep the MIT notice of DuoBar in `LICENSE`.
- App Volume needs macOS 14.2 or later; older systems hide the section.
- Per-app settings: defaults key `appAudio` (by bundle ID, 100 % unmuted entries removed); master output: `appAudioMaster` (device UID, absent = Off); DJ/DAW apps excluded via `appAudioMasterExclude`.
- Energy: with All apps on, one audio stream to the target device runs also in silence (a paused tap would release the apps). Off switch: All apps = Off. Nothing extra runs when Off.
- With TascamVolume running and the US-4x4 as default output, TascamVolume applies the per-app levels (handoff, `TascamHandoffMonitor.swift`).
- Without the local signing certificate each update asks for System Audio Recording again.
- Defaults domain is `com.jurek.statusring`.
- Low Power toggle needs `/etc/sudoers.d/statusring-lowpower` (README, Install step 4); macOS Shortcuts has no Low Power action on the Mac.
- IOBluetooth calls block on the first TCC prompt: always off main. Bluetooth notifications fire several times per event and replay on registration: debounce, never count.
- System menu extras live in `com.apple.MenuBarAgent` on macOS 27 (not ControlCenter). AirPlay targets are not listable by apps (`AVOutputDeviceDiscoverySession` returns 0).
- Instant Hotspot: never call `stopBrowsing` during a join, it ends the XPC connection the enable needs; `InstantHotspotController` defers it. Check `responds(to:)` before every private selector or key.
- macOS gives an app one live Wi-Fi scan per 10 s and answers from its cache in between (`airportd` log). Retries that look for a new network must span more than 10 s.
- `build-local.sh` writes its own folder into the app as update source: never install for good from a worktree. In zsh call `/usr/bin/log`, `log` is a built-in.
- Keychain: an entry written by a self-signed build is locked to that exact build (`cdhash` partition); only a team ID certificate survives updates. Newer builds can update but not delete. `kSecUseAuthenticationUIFail` does not stop permission windows for login keychain entries, `SecKeychainSetUserInteractionAllowed(false)` does. Details: `plans/2026-12-13-saved-wifi-passwords.md`.
- Menu bar slot is 22 pt high: `DuoStatusView` caps the glyph at the Large ring size (`fittedToMenuBar`), because presets scale the ring twice (inside the canvas and the canvas).
- Popover height is fixed at open (`MenuBarController` `fittingSize`): long lists scroll; keep must-see controls outside the scroll view.

## Verify

```
./run-tests.sh
```

Needs Xcode in `/Applications` (sets `DEVELOPER_DIR` itself). Last run: 485 tests, 6 skipped, 0 failures. One class: `./run-tests.sh AppAudioTests`. Log in `build.noindex/xctest.log`.
