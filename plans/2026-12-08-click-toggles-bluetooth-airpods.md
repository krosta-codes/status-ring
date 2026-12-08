# Click-only popover, icon toggles, Bluetooth, full output list, AirPods controls, settings fix

Status Ring 2.2.0 → 2.3.0. Plan written 2026-12-08 from Jurek's feedback with a screenshot of the macOS Sound menu (Control Center) as the reference.

## 1. Goal and done

**User story:** As Jurek, I click the Status Ring glyph and get a popover that works like Control Center: the round icon of each row switches its function (Wi-Fi, Bluetooth, Low Power Mode), the output list holds every device the macOS Sound menu shows, my AirPods' listening mode and Conversation Awareness are set from there, and Settings fits its window.

**Already done in the planning session (2026-12-08):** hover-open switched off (`defaults write com.jurek.statusring duoBar.openOnHover -bool false`, app restarted, read back `0`). The popover now opens on click only. The setting stays in Settings → General; no code change for this.

**Decisions (Jurek, 2026-12-08):**
- Low Power Mode is toggled through a macOS Shortcut (built-in action "Set Low Power Mode"), run by `/usr/bin/shortcuts run`. No privileged helper, no password prompt.
- Bluetooth gets its own row: the icon toggles power; tapping the row opens a panel with paired devices and connect/disconnect, like Control Center.

**Design decisions taken in planning (Jurek may veto; record any change here before building):**
- D1 Icon = toggle, row = detail. `ControlIconBadge` becomes tappable where a toggle exists (Network → Wi-Fi power, Bluetooth → BT power, Battery → Low Power Mode). The rest of the row keeps its current action (detail panel / Battery Settings). The existing trailing Wi-Fi switch (`wifiPowerToggle`, `StatusPopoverView.swift:582`) is removed so there is one control per function. Active state = filled white badge, as today (`PopoverCardBackground.swift:53-64`).
- D2 (revised 2026-12-08, CP0) ~~Shortcut route~~: macOS Shortcuts has no "Set Low Power Mode" action (Jurek checked the app; `WFSetLowPowerModeIntent` exists in ActionKit but only `ToolRenderer/CustomDescriptions_Enums_iOS.json` lists it, not the macOS table). Jurek decided: a sudoers rule. One-time setup writes `/etc/sudoers.d/statusring-lowpower` (mode 440, checked with `visudo -c`) allowing exactly `/usr/bin/pmset -a lowpowermode 0` and `/usr/bin/pmset -a lowpowermode 1` without a password for the user. The app runs `/usr/bin/sudo -n /usr/bin/pmset -a lowpowermode <0|1>` off main via `Process` (target = inverse of current `ProcessInfo.isLowPowerModeEnabled`). Missing rule (`sudo -n` exits 1 with "a password is required"): the row shows a one-line hint ("Set up Low Power toggle: see README") instead of failing silently; README has the exact setup command. State is read back from `ProcessInfo.isLowPowerModeEnabled` plus `NSProcessInfoPowerStateDidChange` (already observed, R6), 10 s timeout (R7).
- D3 Bluetooth power via `IOBluetoothPreferenceSetControllerPowerState` / `IOBluetoothPreferenceGetControllerPowerState` (private symbols in IOBluetooth.framework, declared with `@_silgen_name`; the approach blueutil uses, MIT). State change is already observed (`BluetoothService.swift:14-24`).
- D4 Bluetooth panel: `IOBluetoothDevice.pairedDevices()`, connected ones first, tap = `openConnection()` / `closeConnection()` on a background queue, `IOBluetoothDevice.register(forConnectNotifications:)` plus per-device disconnect notifications for updates (no timer). Footer "Bluetooth Settings…" opens the pane. Same layout as `AudioDevicePanelView` (`UI/AudioOutputRow.swift`).
- D5 New `PopoverModule.bluetooth` case. `StoredOrder.read` appends new cases (`Models/PopoverLayout.swift:39-45`), so Jurek's saved order gets it at the end; no migration.
- D6 Output list = everything the macOS Sound menu lists. Two gaps:
  (a) CoreAudio devices that exist but are filtered out (candidates: aggregates "rekordbox Aggregate Device", "Multi-Output Device" with transport Unknown; filter chain `AudioOutputService.swift:284-294`). Fix the filter so every non-hidden device with output streams shows; keep `canBeDefaultOutput`.
  (b) AirPlay targets (Krosta TV, Hauptschlafzimmer) are not CoreAudio devices until selected, so the current list cannot show them. CP0 spike decides between: (1) private `AVOutputDeviceDiscoverySession` / `AVOutputContext` (lists and selects AirPlay targets inline, like the Sound menu), (2) fallback: an "AirPlay…" row hosting `AVRoutePickerView` (public AVKit, opens the system picker). Prefer (1) if it works on this macOS without entitlements; otherwise (2) and write the reason here.
- D7 AirPods controls, shown in the Audio Output panel under the AirPods entry when the current output is AirPods (as in the screenshot): Listening Mode (Off, Transparency, Adaptive, Noise Cancellation) and Conversation Awareness (Off/On). Only modes the device reports as supported are shown. CP0 spike decides the mechanism: private `IOBluetoothDevice` listening-mode selectors (prior art: NoiseBuddy by insidegui, BSD-2) or the AAP protocol over L2CAP (prior art: LibrePods, GPL-3: **ideas and protocol only, no code**, Status Ring is MIT). If neither works for Conversation Awareness on this macOS, ship Listening Mode only and record it here; if neither works at all, CP3 is BLOCKED and Jurek decides.
- D8 Settings window: the Icon Size block (`App/SettingsView.swift:30-58`) shows a segmented picker **and** a slider for the same value, in a fixed 420 x 360 window (`:150-151`, `:171-177`) that scrolls. Remove the slider and its Small/Large labels (the four presets stay), and let the window size to its content (`.fixedSize(horizontal: false, vertical: true)` on the Form, or a height that fits all release sections). CP1 starts with a screenshot of the current window to confirm this is the bug Jurek means; if the screenshot shows something else, write it here first.
- D9 Energy (STANDARD.md § 12): everything event-driven. Bluetooth device list subscribes only while its panel is open. AirPlay discovery runs only while the output panel is open (discovery sessions cost radio). No new timers.

**CP0 outcomes (2026-12-08, binding, override D3/D4/D6/D7 above where they differ):**
- D3 final: `IOBluetoothPreferenceGet/SetControllerPowerState` via `dlsym` works from a bundle signed like the app (spike: set 0 read back 0, State Off; set 1 read back 1 after 1 s, AirPods reconnect on their own). First call blocks on the TCC prompt "use Bluetooth" (kTCCServiceBluetoothAlways): every IOBluetooth call runs off main; `NSBluetoothAlwaysUsageDescription` must be in `assets/Info.plist` (check). Fallback if denied: badge opens Bluetooth Settings.
- D4 final: `pairedDevices()` works; dedupe by address (one device listed twice); names can differ from CoreAudio names ("AirPods Pro" vs "Jurek’s AirPods Pro"). `closeConnection`/`openConnection` work (open takes ~3 s: pending state). Connect/disconnect notifications fire several times per event and replay on registration: use them only as debounced refresh triggers.
- D6a final: no filter predicate drops a Sound-menu device (T0.7). Fix = the output panel shows every row without hidden scrolling (panel height grows to fit up to 10 rows, scroll only beyond), plus an explicit `!isPrivateAggregate` predicate (`kAudioAggregateDevicePropertyComposition` IsPrivate) so MasterTapEngine's aggregate stays out without relying on `canBeDefault`. Pure-function test on fixtures keeps rekordbox aggregate and Multi-Output, drops the private aggregate.
- D6b final (Jurek): inline AirPlay listing is impossible on 27.2 (`AVOutputDeviceDiscoverySession` 0 devices, `sharedSystemAudioContext` nil; AVRoutePickerView routes only the app's own player). Build an "AirPlay…" row at the end of the output list that opens the macOS Sound menu extra via Accessibility (press the `com.apple.menuextra.sound` / Control Center Sound item). Without Accessibility trust: open Sound Settings → Output instead. A selected AirPlay device then shows as a normal CoreAudio row (transport `airp`). R11 dedupe/async/route field no longer needed. AC5 adjusted: AirPlay targets reachable via the row, and listed once active.
- D7 final (Jurek): Listening Mode only, via CoreAudio HAL properties on the AirPods output device: `lstm` (0x6C73746D, UInt32: 1 Off, 2 ANC, 3 Transparency, 4 Adaptive) and `lsms` (0x6C736D73, support mask bit0 ANC, bit1 Transparency, bit2 Adaptive; Off always). Global scope, main element. Change events via `AudioObjectAddPropertyListenerBlock` on `lstm`, registered only while the output panel is open (D9). No TCC, no entitlement. Conversation Awareness is not built (needs an entitlement-faking helper); README says it stays in the macOS Sound menu. AC6 adjusted accordingly.

**Acceptance criteria:**
- AC1 Network badge tap turns Wi-Fi off and on; `networksetup -getairportpower en0` reads back each state; no trailing switch remains in the row.
- AC2 Bluetooth row exists (appended to the saved order); badge tap toggles power; `system_profiler SPBluetoothDataType | grep State` reads back each state.
- AC3 Bluetooth row tap opens the device panel; AirPods listed; disconnect then connect them from the panel works (audio output follows in `system_profiler SPAudioDataType`).
- AC4 Battery badge tap toggles Low Power Mode via `sudo -n pmset` (D2 revised); `pmset -g | grep lowpowermode` reads back 1 then 0; the row detail shows "Low Power Mode" when on. With the sudoers file absent (or before setup), the tap shows the hint, nothing crashes.
- AC5 Output panel lists every output from the Sound menu screenshot: MacBook Air Speakers, External Headphones (when plugged), BlackHole 2ch, Multi-Output Device, rekordbox Aggregate Device, AirPods, Krosta TV, Hauptschlafzimmer (AirPlay, when on the network); selecting each switches the default output (read back: `system_profiler SPAudioDataType` Default Output, or AirPlay route active).
- AC6 With AirPods as output, the panel shows Listening Mode with the four modes and Conversation Awareness; choosing a mode changes it (confirmed audibly by Jurek or by read-back from the same API) and the checkmark follows changes made in the macOS Sound menu.
- AC7 Settings window shows all sections without an inner scroll bar and without the slider; screenshot before and after.
- AC8 Popover still opens on click only, closes on second click and on outside click (`HoverPopoverInteractionTests` stay green).
- AC9 `./run-tests.sh` green (baseline 363 tests, 6 skipped), plus new unit tests for: badge tap routing (D1), module order append (D5), output filter (D6a, pure function on a fake device list), Low Power pmset command and missing-sudoers result (D2).

## 2. Read first

- `CLAUDE.md` (repo): traps, build without Xcode, `--no-install`, defaults domain.
- `~/Projects/apps/app-standard/STANDARD.md` § 12 (energy) and `UPDATES.md` § Release flow.
- `DuoBar/MenuBar/StatusPopoverView.swift:197-275` module switch; `:332-337` `PopoverDetail`; `:464` Wi-Fi panel wiring; `:582-595` `wifiPowerToggle`; `:648-740` `BatteryStatusRow`.
- `DuoBar/UI/StatusRow.swift` (row with `onActivate`, badge inside `labelContent`).
- `DuoBar/UI/PopoverCardBackground.swift:53-64` `ControlIconBadge`.
- `DuoBar/UI/AudioOutputRow.swift` `AudioDevicePanelView`: copy for the Bluetooth panel and the base for AirPods + AirPlay sections.
- `DuoBar/Services/AudioOutputService.swift:284-370` device filter and sort; `:516` AirPlay transport.
- `DuoBar/Services/BluetoothService.swift`, `DuoBar/Models/SystemStatus.swift:317-322` `BluetoothStatus`, `DuoBar/Models/SystemStatusStore.swift:113-125, 220, 227-240` (store wiring, Wi-Fi power path to copy).
- `DuoBar/Services/WiFiPowerController.swift` (coordinator pattern with read-back, copy for BT and Low Power).
- `DuoBar/Services/BatteryService.swift` (where `isLowPowerModeEnabled` comes from).
- `DuoBar/Models/PopoverLayout.swift` (module order).
- `DuoBar/App/SettingsView.swift` (D8).
- `research/prior-art.md` (append, do not replace).
- No live customer system is touched.

## 3. Tasks

CP0 (lead + research agents, no app code)
- T0.1 Toolchain baseline (lead): run every command of the Verification toolchain table on unchanged code, output into Progress.
- T0.2 Prior art (agent A, parallel): with REA and source reading, study NoiseBuddy, LibrePods, blueutil, SoundSource/Control Center behavior for AirPods modes, AirPlay listing, Bluetooth power. Append a section "Control Center parity" to `research/prior-art.md` (feature matrix, mechanism per feature, license per reusable code). Writes the file after the first solid finding, then appends.
- T0.3 Spike AirPods (agent B, parallel): a throwaway Swift script in `plans/reports/spike-airpods/` that reads and sets the listening mode and Conversation Awareness on the connected AirPods Pro. Report which mechanism works on this macOS (`sw_vers`). Jurek must have the AirPods connected; ask him before running.
- T0.4 Spike AirPlay (agent C, parallel): script in `plans/reports/spike-airplay/` that lists AirPlay targets via `AVOutputDeviceDiscoverySession` and selects one, then back. Report works / fails with error.
- T0.5 Spike Low Power (lead, needs Jurek): check whether "Set Low Power Mode" offers Toggle; Jurek creates the Shortcut per D2; `shortcuts run "Status Ring Low Power Mode"` toggles, `pmset -g` reads back.
- Lead writes the spike outcomes into D2/D6/D7 before CP1.

CP1 (parallel, file-disjoint)
- T1.1 Settings (agent): `App/SettingsView.swift` only. Screenshot before (`screencapture -l <windowID>`), apply D8, screenshot after. Proof AC7.
- T1.2 Output filter (agent): `Services/AudioOutputService.swift` only (and a new test file). Extract the filter into a pure function, fix D6a, unit test. Proof AC5 for CoreAudio devices.
- T1.3 Badge as button (agent): `UI/PopoverCardBackground.swift`, `UI/StatusRow.swift`. Add optional `onToggle` + accessibility label to the badge; `StatusRow` gets `onIconToggle`. Pure UI, no wiring.

CP2 (after CP1; T2.1 and T2.2 parallel, T2.3 waits for both because it owns the shared view)
- T2.1 Bluetooth service (agent): `Services/BluetoothService.swift`, new `Services/BluetoothPowerController.swift`, `Models/SystemStatus.swift` (add `connectedDevices` summary), tests. Power set with read-back (copy `WiFiPowerControlCoordinator`), paired device list, connect/disconnect, notifications.
- T2.2 Low Power service (agent): new `Services/LowPowerModeController.swift`, `Services/BatteryService.swift` (state event), tests (command built, missing-shortcut result from `shortcuts list`).
- T2.3 Wiring (agent): `Models/SystemStatusStore.swift`, `Models/PopoverLayout.swift`, `MenuBar/StatusPopoverView.swift`, new `UI/BluetoothPanelView.swift`. Badge toggles per D1, Bluetooth module + panel, remove trailing Wi-Fi switch. Proof AC1-AC4, AC8.

CP3 (after CP2)
- T3.1 AirPlay (agent): `Services/AudioOutputService.swift` or new `Services/AirPlayRouteService.swift` per the CP0 outcome, `UI/AudioOutputRow.swift`. Proof AC5 AirPlay part.
- T3.2 AirPods (agent, waits for T3.1 since both edit `UI/AudioOutputRow.swift`): new `Services/AirPodsControlService.swift`, section in `UI/AudioOutputRow.swift`. Proof AC6.

CP4 (lead)
- Version 2.3.0 in `VERSION`, README (new features, Shortcut setup steps, energy notes D9, private API note), CLAUDE.md file map and traps, `./build-local.sh` (installs), live walk-through of AC1-AC8, `python3 ~/Projects/apps/app-standard/check.py status-ring`, commit, push, `gh release create v2.3.0`.

## 4. Checkpoints

- CP0 Toolchain green, prior art written, three spikes decided, decisions D2/D6/D7 final. Check: Progress holds outputs; `research/prior-art.md` has the new section.
- CP1 Settings fixed, full CoreAudio output list, tappable badge component. Check: run-tests green, `./build-local.sh --no-install`, before/after settings PNG, output panel PNG.
- CP2 Wi-Fi, Bluetooth, Low Power toggles and Bluetooth panel live. Check: AC1-AC4, AC8 with read-back commands; run-tests green.
- CP3 AirPlay targets and AirPods controls. Check: AC5, AC6 live with Jurek's AirPods and the TV/HomePod on the network.
- CP4 Release. Check: installed app used through the menu bar glyph like a user, AC1-AC9, check.py PASS, release visible on GitHub.

One checkpoint at a time: run the check, commit, write result and evidence into Progress, then start the next.

## 5. How to run it

- Read the whole plan first. You are the lead: you write no code except lead-only tasks (T0.1, T0.5, CP4).
- Per checkpoint, hand parallel tasks to subagents with `model: "sonnet"`; two agents in this repo at once get `isolation: "worktree"`. No fixed cap; scale back if runs die on limits.
- Each brief: task, its files and only those, the bar (its AC and test), output path `plans/reports/<task>.md` written after the first solid finding, report PASS / ISSUES / BLOCKED with evidence. Agents run no git and do not install the app (`--no-install` only).
- Only the lead runs checks, commits (no Claude attribution line) and updates Progress.
- Unplanned finding: write it into this plan before anyone builds it.
- Live steps needing Jurek (AirPods connected, Shortcut creation, audible check): ask in one message, batch them.
- Heavy processes: `swiftc` builds and the XCTest run are heavy; check `memory_pressure | tail -1` before each, one build at a time.
- Do not stop for context. After a compaction, re-read Progress before the next step.
- Last step: commit and push, release v2.3.0.

## 6. Proof

### Verification toolchain

| Tool | Command | Binary |
|---|---|---|
| Unit tests | `./run-tests.sh` | `/Applications/Xcode.app` xcodebuild (set by script) |
| Build, no install | `./build-local.sh --no-install` | `swiftc`, 26.x SDK |
| Build + install | `./build-local.sh` | same, then restarts `/Applications/StatusRing.app` |
| Window screenshot | `screencapture -l <id> out.png` (id via `osascript`/`GetWindowID` or `screencapture -w` interactive) | `/usr/sbin/screencapture` |
| Shortcuts | `shortcuts list`, `shortcuts run "<name>"` | `/usr/bin/shortcuts` |
| Read-backs | `networksetup -getairportpower en0`, `pmset -g`, `system_profiler SPBluetoothDataType SPAudioDataType`, `defaults read com.jurek.statusring` | system |
| App standard | `python3 ~/Projects/apps/app-standard/check.py status-ring` | python3 |
| REA | MCP `rea` | connected in this account |

No browser check applies (native Mac app). The live check is the installed app used through the menu bar glyph, with screenshots of each panel in `plans/reports/`.

### Red tests (make the change, see it fail, undo with the exact reverse edit)

- D5: drop `case bluetooth` from `allCases` order handling → order-append test fails.
- D6a: re-add the dropped filter predicate → filter test fails on the aggregate fixture.
- D1: route the Network badge tap to `showDetail(.network)` → badge routing test fails.
- D2: change the pmset argument constant (e.g. `lowpowermode` to `lowpower`) → command test fails.

Before each commit read the actual changed files, never an agent's summary. A check that could not run is "unverified" and blocks done.

## 7. Progress

### CP0 (2026-12-08)

- T0.1 Toolchain baseline: `./run-tests.sh` on a55e383: `Executed 363 tests, with 6 tests skipped and 0 failures`, exit 0. Memory: 35 % free, swap 3.3/4 GB; Jurek: "Build anyway". Read-backs: Wi-Fi On, BT State On, AirPods Pro connected and default output, `lowpowermode 0`, `duoBar.openOnHover = 0`. Sound devices (system_profiler): J Dog Microphone, BlackHole 2ch, External Headphones, MacBook Air Microphone/Speakers, AirPods Pro, rekordbox Aggregate Device, J&J, Multi-Output Device.
- T0.2 Prior art: PASS, section "Control Center parity (2026-12-08)" appended to `research/prior-art.md`.
- T0.7 CoreAudio dump: PASS (`plans/reports/coreaudio-dump.md`). All six expected Sound-menu outputs pass the current filter chain (`selectableOutputDevices`); only devices with 0 output streams drop (mics, AirPods input, J&J). D6a premise refuted. MasterTapEngine's private aggregate is today excluded only by `canBeDefaultDevice(output) = 0`; robust marker is `kAudioAggregateDevicePropertyComposition` IsPrivate = 1. Lead check: `SystemStatus.selectableOutputs` drops only `!isAlive` and duplicates; `AudioDevicePanelView` (`UI/AudioOutputRow.swift` ~45-52) renders the list in a `ScrollView` in a fixed-height panel, so rows past the first few are below the fold without a visible cue. Most likely cause of "missing" devices.
- T0.3 AirPods: PASS (`plans/reports/T0.3-airpods.md`). Listening mode via CoreAudio HAL on the AirPods output device: `lsms` mask 0x7 (ANC, Transparency, Adaptive), `lstm` set 4 read back 4, restored 3 ("RESTORED check: original 3 final 3 -> OK"); property listener fires on change (own sets; Sound-menu change unverified, verify live in CP3). Plain unsigned binary suffices, no TCC. Conversation Awareness: `AVOutputContext sharedSystemAudioContext -> nil` without entitlement; works only from a helper with `DYLD_INSERT_LIBRARIES` interposing `SecTaskCopyValueForEntitlement`, signed with hardened runtime + `allow-dyld-environment-variables` + `disable-library-validation`. Jurek decides (D7).
- T0.4 AirPlay: ISSUES, listing impossible (`plans/reports/T0.4-airplay.md`): `dns-sd` sees Krosta TV + Hauptschlafzimmer, `AVOutputDeviceDiscoverySession initWithDeviceFeatures:1` 0 devices for 10 s, `sharedSystemAudioContext` nil. Jurek: "AirPlay…" row opens the Sound menu (D6b final).
- T0.6 Bluetooth: PASS (`plans/reports/T0.6-bluetooth.md`): power get/set, pairedDevices (10), close/openConnection, notifications all work from a signed bundle after one TCC Allow. Lead read-back after spike: BT State On, AirPods Pro default output, no spike processes.
- Decisions: Conversation Awareness dropped, Listening Mode only (Jurek). CP0 done.
- T0.5 Low Power: Shortcut route dead, D2 revised to sudoers (Jurek). Rule set up by Jurek 2026-12-08: `/etc/sudoers.d/statusring-lowpower` root:wheel 440; `sudo -n -l` lists `NOPASSWD: /usr/bin/pmset -a lowpowermode 0, /usr/bin/pmset -a lowpowermode 1`; `sudo -n /usr/bin/pmset -a lowpowermode 0` exit 0 (no state change).

### CP1 (2026-12-08)

- T1.1 Settings (5aac926): one Icon Size picker (menu style), slider and caption removed, window `.frame(width: 420)` + `.fixedSize(vertical)`. Before: `plans/reports/cp1/settings-before.png` (Icon Size twice, segmented picker clipped "mall", slider, only Menu Bar visible). After: `plans/reports/cp1/settings-after.png`, window 420x825, all four sections visible, no inner scroll bar. AC7 PASS.
- T1.2 Output filter (a79e27b): `AudioOutputFilter.isSelectable` pure function + `isPrivateAggregate` predicate; `AudioOutputFilterTests` 4 tests; red check (predicate removed) 1 failure `testDropsPrivateAggregateEvenIfCanBeDefault`, restored. Panel list sized for 10 rows, visible scroll bar. Live (new build): output panel lists AirPods Pro, External Headphones, MacBook Air Speakers, BlackHole 2ch, Multi-Output Device, rekordbox Aggregate Device (`plans/reports/cp1/output-panel.png`). AC5 CoreAudio part PASS (selection read-back pending CP4 walk-through).
- T1.3 Badge (510f543): `ControlIconBadge(onToggle:)`, `StatusRow(onIconToggle:)` with sibling buttons, `BatteryStatusRow` moved to `UI/BatteryStatusRow.swift` with `onToggle`, `isIconActive`, `onActivate`; `RowTapRouting` + `RowIconToggleTests` (5).
- Lead check on merged main (a15a5ad): `./run-tests.sh` Executed 372 tests, 6 skipped, 0 failures; `./build-local.sh --no-install` built (signed with certificate). Popover opens on click, closes on second click (live, new build). Installed 2.2.0 restored afterwards.
- Unplanned finding (T1.2): the popover window height is fixed at show time (`MenuBarController` `fittingSize`), about 7 device rows fit; more rows scroll with a visible bar. With 6 outputs plus the AirPlay row it fits today. Not built further; T3.1 must keep the AirPlay row inside the visible area (check with screenshot).

### CP2 (2026-12-08)

- T2.1 (3866eb2) Bluetooth power controller + device service, 8 tests. T2.2 (ef81845) LowPowerModeController, 5 tests, red check (`lowpowermode` to `lowpower`) failed then restored. T2.3 (18380a7) wiring, 8 tests (`BluetoothWiringTests`), red checks: Network badge routed to showDetail 5 failures, `.bluetooth` filtered from StoredOrder append 3 failures, both restored. 9 new strings in all 6 lprojs.
- Lead check on main 18380a7: `./run-tests.sh` Executed 393 tests, 6 skipped, 0 failures; `./build-local.sh` installed and restarted /Applications/StatusRing.app.
- Live (installed build, clicks on the real glyph, screenshots in `plans/reports/cp2/`):
  - AC1 PASS: Network badge tap, `networksetup -getairportpower en0` Off, tap again On, network back (`ping` ok). Row shows "Wi-Fi disabled" (`wifi-off.png`); no trailing switch in the row (`popover.png`).
  - AC2 PASS: Bluetooth row appended at the end of Jurek's saved order; badge tap `system_profiler` State Off (`bt-off.png`, Audio Output fell back to External Headphones), tap again State On, AirPods reconnected.
  - AC3 PASS: Bluetooth panel lists 9 paired devices, AirPods Pro first with checkmark (`bt-panel.png`); tap disconnects (AirPods gone from Connected, default output External Headphones, panel updates live `bt-disconnected.png`), tap again reconnects (Connected: Jurek’s AirPods Pro, default output AirPods Pro). No TCC prompt appeared (existing grant for the signed identity).
  - AC4 PASS: Battery badge tap `pmset -g` lowpowermode 1, badge filled, detail "Low Power Mode" (`lowpower-on.png`); tap again lowpowermode 0. Missing-sudoers hint path: unit-tested only (needs removing the sudoers file), live unverified.
  - AC8 PASS (partial live): Network row tap opens Wi-Fi panel with its switch (`wifi-panel.png`); second glyph click closes the popover. Outside click covered by `HoverPopoverInteractionTests` only.
- Notes: Bluetooth glyph is `dot.radiowaves.left.and.right` (no public Bluetooth SF Symbol). Paired devices are read off main on every popover open (needed for the row detail); notifications only while the panel is open.

### CP3 (2026-12-08)

- T3.1 + T3.2 (ca9c257): `AirPlayMenuOpener` (AX lookup in `com.apple.MenuBarAgent` extras, then ControlCenter, for `com.apple.menuextra.sound`; press if trusted, else Sound Settings `?output`), `AirPodsListeningModeService` (lstm/lsms, listener while panel visible), 16 tests. T3.1b (footer): AirPlay moved from the scroll list into the panel footer above "Sound Settings…", 1 test. Main: `./run-tests.sh` Executed 410 tests, 6 skipped, 0 failures; installed.
- Live AC6 PASS: Listening Mode section under the selected AirPods (Off, Transparency, Adaptive, Noise Cancellation; `cp3/output-panel.png`); tap Adaptive, CoreAudio read-back `lstm` 4; tap Transparency, 3. External change (separate process sets `lstm` 2, as the Sound menu would): checkmark moves to Noise Cancellation without reopening (`cp3/mode-external-anc.png`); restored 3.
- Live AC5 AirPlay part: row tap closes the popover and opens System Settings, Sound, Output tab (`cp3/airplay-sound-settings.png`). That list does NOT contain Krosta TV / Hauptschlafzimmer although `dns-sd -B _airplay._tcp` sees both. Sound is not in Jurek's menu bar (MenuBarAgent extras: only controlcenter, clock). Jurek decided: he shows Sound in the menu bar; then the row presses the real Sound menu (direct route, to be verified live). Footer visible without scrolling (`cp3/output-footer.png`).
- Unplanned finding (written before build): first AirPlay row placement at the end of the scroll list was below the fold once Listening Mode shows; fixed by T3.1b.

### CP4 (2026-12-08)

- Jurek put Sound in the menu bar (MenuBarAgent extras now list `com.apple.menuextra.sound`). Live AC5 AirPlay PASS: footer "AirPlay…" closes the popover and opens the macOS Sound menu listing Krosta TV and Hauptschlafzimmer (`cp3/airplay-sound-menu.png`). An AirPlay target was not selected (would route Jurek's audio to the TV): unverified by choice.
- Live AC5 selection PASS: panel tap BlackHole 2ch, `system_profiler` Default Output BlackHole 2ch, Listening Mode hidden (`cp4/output-blackhole.png`); tap AirPods, Default Output Jurek’s AirPods Pro, `lstm` 3.
- Unplanned finding, fixed by the lead (3 lines, brief longer than the work): `SystemStatusStore.refresh()` only runs on wake, so the Bluetooth row showed "On" instead of connected devices until the panel had been opened, and the Low Power hint never cleared. `setPopoverActive(true)` now clears the hint and calls `refreshBluetoothDevices()`. Live: first popover open after install shows "AirPods Pro" (`cp4/popover-2.3.0.png`).
- VERSION 2.3.0, README (features, Low Power sudoers step, Sound-in-menu-bar step, private API and energy notes, no Conversation Awareness), CLAUDE.md (file map, traps). `./run-tests.sh` Executed 410 tests, 6 skipped, 0 failures; `./build-local.sh` installed 2.3.0 (`CFBundleShortVersionString` 2.3.0).
- `check.py /Users/user/Projects/apps/status-ring`: MUST fails `license-notice` and `license-trademark` (NOTICE, TRADEMARK.md missing; standard wants Apache-2.0 + Krosta marks, Status Ring is an MIT fork of DuoBar; same gap in 2.2.0). Jurek decided after release: keep MIT, add NOTICE (Jurek copyright + DuoBar credit) and TRADEMARK.md (Krosta, Jurek Krosta, Status Ring marks; DuoBar not claimed). Then `check.py` exit 0 (only SHOULD `tests` remains). Fork rule added to app-standard STANDARD.md. `.gitignore` gained `data/`, `*.db`. Note: `check.py status-ring` (bare name) resolves wrongly; use the absolute path.
- AC summary: AC1-AC6 PASS live, AC7 PASS, AC8 PASS (outside click via tests only), AC9 PASS (410 tests). AC4 missing-sudoers hint: unit-tested only.

## Review findings

Sonnet review 2026-12-08, full report `plans/reports/plan-review-2026-12-08.md`. Cited line numbers checked out. Every finding below is binding and overrides the sections above where they differ.

- R1 `wifiPowerToggle` also feeds the Wi-Fi panel (`StatusPopoverView.swift:466`, `UI/NearbyWiFiView.swift:6,64`, lead-verified). D1 removes only the trailing switch in the Network row; the Wi-Fi panel keeps its switch. Without the trailing view, `stateText` shows again (`StatusRow.swift` ~125): recheck widths in `PopoverRenderTests.swift:95-107`.
- R2 The badge sits inside the row's Button (`StatusRow.swift:60-86`). T1.3 restructures the row into sibling buttons (badge button, label button); no nested Buttons. Test a tap target per region.
- R3 Battery is `Button { BatteryStatusRow }` with its own badge (`StatusPopoverView.swift:224`, `:648`), not a StatusRow. T1.3 also owns `BatteryStatusRow`: add `onToggle` and `isIconActive` (Low Power on). Since BatteryStatusRow lives in `StatusPopoverView.swift`, move it to new `UI/BatteryStatusRow.swift` in T1.3 so T2.3 keeps sole ownership of StatusPopoverView. New params get defaults (inits in `PopoverRenderTests.swift:8-41`, `BatteryTimeEstimateTests.swift:57`).
- R4 `.bluetooth` detail must be added to every switch in StatusPopoverView: `module(for:)`, `cardTitle`, `panelTitle`, `detailPanel` (~`:359-380`, `:459`) and `module(_:)` (`:198-270`). Titles must match for the flying-title animation (`UI/DetailTitleFlight.swift`).
- R5 `BluetoothStatus(isAvailable:isPoweredOn:)` is called in `Models/DebugStatusScenario.swift:158-165`, `DuoBarTests/DuoGlyphStateTests.swift:335`, `DuoBarTests/StatusEventDetectorTests.swift:29`. New `connectedDevices` gets a default value. `DebugStatusScenario.swift` joins T2.1's file list. New set-power and low-power calls respect the debug overrides (`SystemStatusStore.swift:34,115,227`). Fix the `connectedDevices` type in T2.1 first; T2.3 builds on it (sequential, as planned).
- R6 `BatteryService.swift:70-77` already observes `NSProcessInfoPowerStateDidChange` (lead-verified). T2.2 does not touch BatteryService.swift.
- R7 `shortcuts run` is slow and async; the synchronous read-back pattern of `WiFiPowerController.swift:52-78` does not fit. T2.2: run the Shortcut off main via `Process`, finish on the power-state notification or a 10 s timeout (no polling), badge shows a pending state meanwhile.
- R8 `DuoBarTests/LocalizationTests.swift` checks a `requiredKeys` list across 6 lprojs. Every new string goes into every `Localizable.strings` and into that list (part of AC9). Owner: the task that adds the string; T2.3 collects them at the end of CP2 to avoid clashes.
- R9 D3/D4 rely on private `IOBluetoothPreferenceSetControllerPowerState` and on `pairedDevices`/`openConnection` on Darwin 27.2. New CP0 spike T0.6: run them from a build signed like the installed app (TCC Bluetooth grant; check entitlements file). Fallback if power set fails: badge opens Bluetooth Settings; record it in D3.
- R10 D6a cause is a guess. New CP0 step T0.7: dump every CoreAudio device with each predicate result (output streams, hidden, canBeDefault, alive, transport) into `plans/reports/coreaudio-dump.md` before T1.2. T1.2's test must keep MasterTapEngine's private aggregate (`MasterTapEngine.swift:95-101`) excluded.
- R11 A selected AirPlay target turns into a CoreAudio `.airPlay` device: dedupe it against the discovered list. `onSelect` is sync, AirPlay selection is async: give the panel a pending state. `AudioDeviceStatus` gets a route/source field with a default (many test inits). T3.1 file list adds `Models/SystemStatus.swift` and `MenuBar/StatusPopoverView.swift` (output panel wiring ~`:470-480`); T3.2 waits for T3.1 (both already sequential).
- R12 The popover closes when another window becomes key (`MenuBarController.swift` ~`:161-174`, `:453`). `AVRoutePickerView`, Bluetooth/Shortcuts permission prompts and AirPlay sessions can dismiss it. AC8 adds manual checks for each; T0.4 also runs discovery from the signed local build, not only a script.
- R13 AC6 "checkmark follows Sound-menu changes" needs an event source. Make it conditional on the T0.3 spike: if the mechanism has change events, use them; otherwise read on panel open only (no timer, D9) and say so in the README. Run the spike with audio playing (AAP may contend with bluetoothd).
- R14 The D5 red test as written cannot run (`allCases` is synthesized). Replace it with: a test that stores an order without `bluetooth` and asserts it is appended; red change = filter `.bluetooth` out of `StoredOrder.read`'s append loop. AC9 names the new test files.
- R15 Worktree merges: the lead merges agent worktrees in task order (T1.1, T1.2, T1.3, then T2.1, T2.2, T2.3, ...) and runs `./run-tests.sh` after each checkpoint's merges, one heavy build at a time. The Xcode project uses synchronized folder groups (4 `PBXFileSystemSynchronizedRootGroup`, lead-verified), so new files need no pbxproj edit; T0.1 confirms with a trivial file. Deployment target is 13.0 (`project.pbxproj:252`): new APIs need `#available` guards.
