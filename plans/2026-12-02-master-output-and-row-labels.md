# Master output and visible per-app routes in App Volume

Status Ring 2.1.1 → 2.2.0, plus a matching change in TascamVolume (`~/Projects/apps/tascam-volume`). Plan written 2026-12-02.

## 1. Goal and done

**Why:** on 2026-12-02 a WhatsApp call played only on the MacBook Air speakers. The cause was a saved Status Ring route (`appAudio["net.whatsapp.WhatsApp"].outputUID = "BuiltInSpeakerDevice"`), which works, but nothing in the App Volume row shows it: the output menu's label is a generic `speaker.wave.2.circle` icon (`DuoBar/UI/AppVolumePanelView.swift:190-193`), the checkmarks are only inside the menu. Jurek also wants one control that sends every app to one device.

**User story:** As Jurek, I open App Volume and see in every row which output that app plays on. At the top, an "All apps" picker sends every app (calls included) to one device in one click, without losing the routes I set per app; set back to Off, each app returns to its own route.

**Decisions (Jurek, 2026-12-02):**
- Master overrides the **output only**. Per-app volume and mute keep applying under the master.
- Master UI: **first row of App Volume**, "All apps" with a menu: Off, then every selectable output. Off = per-app routes apply.
- Row label: the **device name** as the menu's label ("MacBook Air Speakers", "Default"), checkmark inside the menu stays.

**Design decisions taken in planning (Jurek may veto; record any change here before building):**
- D1 Master is stored as its own key `appAudioMaster` (String device UID, absent = Off) in the `com.jurek.statusring` domain, next to `appAudio`. `appAudio` is never rewritten by the master, so every per-app route survives.
- D2 While the master is on and its device is not the TascamVolume handoff device, Status Ring runs **one master engine**: a global process tap (`CATapDescription(stereoGlobalTapButExcludeProcesses:)`, muted when tapped, drift compensation on) to the master device. It excludes: Status Ring's own processes, TascamVolume, the master exclusion list (D4), and the processes of apps that have their own engine (D3). A global tap also catches apps that pick their own device inside the app (WhatsApp keeps its own call speaker in `~/Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Library/Preferences/group.net.whatsapp.WhatsApp.shared.plist`, key `WACallDeviceTypeAudioPlayback`, currently `A4-C1-39-9D-36-74:output` = soundcore P31i) and processes that appear after a rebuild. The master engine runs even when the master equals the current default output, for that reason.
- D3 Under the master, an app whose setting has volume < 1 or muted keeps its own `AppTapEngine`, retargeted to the master device. An app whose setting is only a route gets no own engine; the master engine plays it.
- D4 Master exclusion list: `appAudioMasterExclude` (array of bundle ID prefixes) in Status Ring's domain, default `["com.native-instruments.", "com.ableton.live", "com.pioneerdj."]`. DJ and DAW apps keep their own device path. Editable with `defaults write`. **One list for both apps (review 6):** Status Ring owns it; TascamVolume reads the same key from `com.jurek.statusring` (same default constant) for D7. An excluded app is outside the master entirely: `owner` gets the exclusion decision and returns today's (no-master) result for it, so its own route, volume and mute still apply.
- D5 Master device not connected: the master acts as Off (per-app routes apply), the saved value stays and applies again when the device returns. The picker shows the saved name with "(not connected)".
- D6 Master = the TascamVolume handoff device (US-4x4) while the handoff is active **and the US-4x4 is the default output** (review 4: `active` alone does not mean default, `TascamHandoffMonitor.swift:23-26`): no master engine (TascamVolume's main tap already plays every app on the interface). Every app follows the default; apps with volume or mute go `.tascam` as today. TascamVolume treats every entry's `outputUID` as nil while this is the case. In every other case with master = US-4x4 (handoff inactive, or default elsewhere), the master engine runs to the US-4x4 like any other device.
- D7 Master = another device while the US-4x4 is the default output and TascamVolume runs: TascamVolume keeps excluded apps (its `excludedBundlePrefixes`) and its own process on its path, and puts **every other process** out of its main tap and zone 2 (like a routed app today, `GainEngine.swift:173-177`), because Status Ring's master engine plays them.
- D8 System sounds (`systemsoundserverd`) follow the master. Accepted, written in the README.
- D9 Energy (rewritten after CP0 (c), Jurek 2026-12-02: "IO always runs"): a muted tap releases its mute while the aggregate IO is stopped, so the master engine never pauses. While the master is on and has a target, its IO runs, including in silence; no pause, no wake listeners, no backstop timer. The cost is measured in CP2 (AC10: CPU under 1 % in silence) and stated in the README with the off switch (master = Off). With Bluetooth headphones as master, the headphones stay awake while the master is on; README says so. No timer runs while the master is Off. (Old design, disproven: pause IO while no covered process has `IsRunningOutput`, tap keeps originals muted.)
- D10 Fail-safe (review 3): if the master engine fails to start, or the permission detector sees only zeros for 3 s while a covered process plays and permission is not yet proven, the master engine is dropped (unmutes every app, they play on their own output), `masterFailed` stores the signature (target plus exclusion set) so it is not retried until something real changes, and the panel shows the permission line. `tick()` and `updateTickTimer()` count the master engine.
- D11 Own output (review 1, confirmed by CP0 (d)): the master tap must never capture Status Ring's own process; without the exclusion it captures and mutes its own output and a unity-gain loop holds at -9.8 dB with no source. CP0 (d): the own process object exists from the process's first CoreAudio call of any kind (not first IO), so the store puts it into the exclusion list at tap creation (look up `getpid()` via `kAudioHardwarePropertyTranslatePIDToProcessObject` or the raw list). Safety net stays: after every master engine start, the store re-reads the raw process list; if Status Ring's own process object is new or was missing from the exclusion list, it rebuilds once (make before break). `--list-audio-apps` cannot show this because grouping drops the own PID (`AppAudioGrouping.swift:30`).
- D12 Rebuild debounce (review 11): master engine rebuilds caused by process list changes are debounced to 300 ms, so a burst of helper processes (browsers) causes one rebuild, not many. **Crossfade (CP0 (b)):** two muted global taps alive at once both pass the full signal (+5.7 dB for the whole overlap; the original stays muted, no gap). So make before break is a crossfade: the new master engine starts with output gain 0, once its IO runs it ramps 0→1 over 15 ms while the old one ramps 1→0 over the same 15 ms (equal-gain sum), then the old one is destroyed. T2 gives the master engine a rampable gain (`fadeIn()`, `fadeOut(completion:)`), T3 drives the swap.

- D13 (added during CP2, 2026-12-02): an input-only device as master (possible via `defaults` or a device that loses its outputs) started the master engine without error, muted every app and played them nowhere; the permission detector does not fire once permission is proven (CP2 live, `plans/reports/M-CP2-live.md`). Fix: the master counts as connected only when the device has output streams (store passes an output-capable `deviceExists` for the master to `owner`, `masterEngineTarget`, `routeLabel`, and `masterConnected`); same rule for per-app routes. Not adopted: dropping on "input 0 for 3 s while a covered app plays" regardless of permission, because browsers keep silent streams open and would drop the master constantly. AC13 proof: a debug-only fault injection `appAudioDebugFailMaster` (read only while `appAudioDebug` is true) makes `MasterTapEngine.start()` throw, so the start-failed path and the unmute can be measured live.

**Prior art (`research/prior-art.md`, 2026-12-02):**
- No checked product (SoundSource, FineTune, Fader, Background Music, eqMac) has an "all apps to X" override; their master is the system default and per-app pins win. Status Ring's master is new ground, built as a resolver (master, else pin, else default) that never rewrites pins, as D1 and D3 already do.
- Device gone: play on default, keep the pin, show it as unavailable, re-apply on return. Matches AC5 of the 2026-11-25 plan and D5 here.
- Row display: Fader (MIT) shows a device name per route in each app row; `Fader/UI/AppRowView.swift` and `Audio/MixerEngine+Taps.swift` may be reused under MIT with the NOTICE kept. FineTune is GPL: ideas only.
- SoundSource (6.2+) exempts FaceTime and Phone call audio from per-app processing. **Not adopted:** Jurek explicitly wants WhatsApp calls to follow the master. Risk to watch in AC12: voice processing cancels echo against the signal it sent to its own device; played on another device with a different delay, the far end may hear echo when the master is a speaker. If AC12 shows echo, add a per-app "keep out of master" toggle (decision for Jurek, write it here first).

**Acceptance criteria:**
- AC1 Row label: every App Volume row shows its route as text: the device name when `outputUID` is set and the device exists, "Default" otherwise, and the device name plus " (not connected)" when the device is missing. Proof: unit test on the label function plus a rendered panel PNG.
- AC2 Master picker: the first row of App Volume is "All apps" with a menu (Off, then every selectable output, checkmark on the current choice). Choosing a device writes `appAudioMaster`; Off removes the key. `defaults read com.jurek.statusring appAudioMaster` shows the UID, or "does not exist" after Off.
- AC3 Override: with master = BlackHole 2ch and a test sound playing from an app with no entry, BlackHole's input carries the signal (RMS above -50 dBFS) and the original output is silent for that app. With master Off, BlackHole carries nothing (RMS below -80 dBFS).
- AC4 Routes survive: an app routed to device A, master set to B, then Off: `appAudio` is byte-identical before and after (diff of `defaults export`), and the app plays on A again.
- AC5 Volume under master: an app at 30 % keeps 0.30 ±0.02 output/input peak ratio in the debug log while the master is on (its own engine targets the master device).
- AC6 Rows under master: while the master is on and connected, each row's output menu shows the master device name in secondary color with the help text "Set by All apps", and is disabled. Per-app routes are not changed.
- AC7 Master device gone: unplug or remove the master device (use BlackHole: not removable live, so test via the ownership unit test with `deviceExists` false) → behaves as Off; picker label shows "(not connected)".
- AC8 TascamVolume, master = US-4x4: unit test on TascamVolume's resolver: every entry's effective `outputUID` is nil. Live (only when the US-4x4 is plugged in): an app with a route to MacBook speakers plays on the interface and follows the volume keys.
- AC9 TascamVolume, master = other device while US-4x4 is default: resolver unit test puts every non-excluded, non-self process into `routed`. Live (only with the US-4x4): music plays only on the master device, not doubled on the interface; Traktor still plays on the interface.
- AC10 Energy (D9 rewritten): with the master on and nothing playing for 10 s, `top -l 2 -stats pid,cpu -pid <StatusRing PID>` shows under 1 % CPU, and with the master Off no master engine exists (debug log has no `master` line). The README states the always-on cost and the off switch.
- AC11 Normal use: per-app slider, mute, per-app output menu, master volume slider, output and input switching, popover open and close all still work; all existing tests pass.
- AC13 Fail-safe: with the master on, revoke System Audio Recording for Status Ring (or simulate with a start failure in a unit-free live test by setting the master to a device that fails to start): within 5 s every app is audible on its own output again (BlackHole procedure on the original route, or Jurek listens). Debug log shows `master dropped`.
- AC14 Own output: with master = BlackHole and one per-app engine running, the debug log shows the own process object in the master exclusion set and BlackHole's level does not grow over 30 s (no feedback).
- AC12 Live call (needs Jurek, see Proof): during a WhatsApp call, master = MacBook Air Speakers puts the other person's voice on the speakers; master = soundcore P31i puts it on the headphones; no crackle, and the other person reports no echo of their own voice.

## 2. Read first

| File | Lines | Why |
|---|---|---|
| `~/Projects/apps/status-ring/plans/2026-11-25-per-app-volume.md` | all | The build this extends: contract, ownership rules, handoff, permission detector, energy rules. Keep every AC there green. |
| `DuoBar/UI/AppVolumePanelView.swift` | all (200) | The panel. Rows 80-200, output menu 163-199, header 11-27. AC1, AC2, AC6 change this file. |
| `DuoBar/Models/AppAudioOwnership.swift` | all (30) | `owner(setting:defaultOutputUID:deviceExists:handoff:)`. Gets a `master` parameter. |
| `DuoBar/Models/AppAudioSettings.swift` | all (100) | `AppAudioSetting`, `AppAudioSettingsStore` (load, save, notification). The master key is read and written here. |
| `DuoBar/Models/AppAudioStore.swift` | 50-120 (state), 160-240 (public API, write), 260-330 (reconcile, applyEngine), 420-491 (timers, tick) | Reconcile loop, engine life cycle, make before break, debug log line. The master engine lives here. |
| `DuoBar/Services/AppTapEngine.swift` | all (216) | Per-app engine. Copy for the master engine: same aggregate, IOProc and `render`, but a global tap with an exclusion list, plus `pauseIO()` / `resumeIO()`. |
| `DuoBar/Services/AppAudioService.swift` | 98-143, 130-161 (snapshot filters bundle-less and own processes) | Process list and `IsRunningOutput` listeners, snapshot with PIDs and process objects. The master engine's exclusion list and IO wake come from here. |
| `DuoBar/Services/TascamHandoffMonitor.swift` | 1-60, 95-115 | When the handoff counts as active, which UID it reports. |
| `DuoBarTests/AppAudioTests.swift` | all | Test style for settings, ownership, grouping. New tests go here. |
| `DuoBarTests/LocalizationTests.swift` | 1-40, 83-100 | Every new string needs a key in every supported `.lproj`; check whether new keys must join `requiredKeys`. |
| `DuoBarTests/PopoverRenderTests.swift` | 53-67, 94+ | How views are rendered to PNG in tests. Copy for the App Volume panel render. |
| `build-local.sh`, `run-tests.sh` | all | Build and install (`swiftc`, signs with "DuoBar Local Signing"), XCTest runner. |
| `README.md` | "What it does", App Volume part | Document the master and D8. |
| `~/Projects/apps/tascam-volume/Sources/TascamVolume/PerAppSettings.swift` | all | Reads `appAudio` from Status Ring's domain. Reads `appAudioMaster` too. |
| `~/Projects/apps/tascam-volume/Sources/TascamVolume/GainEngine.swift` | 120-200 | Process sorting: excluded, routed, own tap, call. D6 and D7 change this. |
| `~/Projects/apps/tascam-volume/README.md` | "Per-app volume (Status Ring)", "Energy" | Contract text to extend; the proof that muted taps hold while IO is stopped. |
| `~/Projects/apps/tascam-volume/Package.swift`, `build.sh`, `install.sh` | all | Build; there is no test target yet (T5 adds one). |
| `~/Projects/apps/app-standard/STANDARD.md` | section 12 | Battery rules (D9). |
| `research/prior-art.md` (in this repo) | all | SoundSource, FineTune, Background Music, eqMac: how they show a row's output and whether they have a master override. Written during planning. |

No live customer system is touched. Both apps are personal Mac apps; Status Ring is public on GitHub (`krosta-codes/status-ring`), so the README must read well for strangers.

## 3. Tasks

Each task owns its files. Subagents get only their files.

**T1 Model: master key, ownership, row label (Status Ring).** Files: `DuoBar/Models/AppAudioSettings.swift`, `DuoBar/Models/AppAudioOwnership.swift`, `DuoBarTests/AppAudioTests.swift`.
- `AppAudioSettingsStore`: `loadMaster() -> String?`, `saveMaster(_ uid: String?)` on key `appAudioMaster` (add the key to `PreferenceKeys` only if T1 may touch that file; otherwise a `static let` in `AppAudioSettingsStore`), posts the same notification. `loadMasterExclude() -> [String]` with the D4 default.
- `AppAudioOwnership.owner(...)` gets `master: String?`. Effective target: master if set and `deviceExists(master)`, else today's rule. D6: master == handoff device and handoff active → effective outputUID nil, so `.tascam` for volume/mute entries, `.untouched` otherwise. New `AppAudioOwnership.masterEngineTarget(master:, deviceExists:, handoff:) -> String?` (nil = no master engine). Under an active master, an entry with only a route returns `.untouched` (the master engine plays it, D3); an entry with volume or mute returns `.statusRing(master)`.
- Pure label function `AppAudioOwnership.routeLabel(setting:, master:, outputs: [(uid, name)], deviceExists:) -> (text: String, overridden: Bool, missing: Bool)` for AC1 and AC6 (strings resolved in the view; return an enum or keys, not localized text, so the test needs no bundle).
- Pure function `AppAudioOwnership.masterExclusion(processes: [(objectID, pid, bundleID, groupBundleID)], ownPID:, tascamBundle:, excludePrefixes:, appsWithEngine: Set<String>) -> [AudioObjectID]` (review 15), and `isMasterExcluded(bundleID:, prefixes:)` used by `owner` (review 6).
- `masterEngineTarget` takes `defaultOutputUID` (review 4): returns nil only for off, missing, or master == handoff device with handoff active and default == handoff device.
- Tests: master off = old behavior (every existing ownership test unchanged); master on, route-only entry → untouched; master on, 30 % entry → statusRing(master); master missing → old behavior (AC7); master == handoff device active and default == it → tascam / untouched (D6); master == handoff device active but default elsewhere → statusRing(master) and engine target = master; excluded app (Traktor) under master → old result; exclusion function: own PID, TascamVolume, prefix on own and group bundle ID, engine apps, bundle-less process stays covered; `masterEngineTarget` for: off, missing, handoff device active, handoff device inactive, other device; label cases for AC1 and AC6; master key round trip and default exclusion list.
- Pitfall: `owner` is called by `AppAudioStore.reconcile` (T3); keep a default `master: String? = nil` so the store still compiles before T3 lands.
- Proof: `./run-tests.sh AppAudioTests` green.

**T2 Master engine (Status Ring).** Files: new `DuoBar/Services/MasterTapEngine.swift` only.
- Copy `AppTapEngine` (aggregate description, buffer 512, `setInterfaceInputs(on: false)`, `render`, gain ramp). Differences: `CATapDescription(stereoGlobalTapButExcludeProcesses: excluded)`, name "Status Ring master", gain fixed 1 (no per-app gain), rampable output gain for the crossfade (D12: starts at 0, `fadeIn()`, `fadeOut(completion:)` over 15 ms), `peaks` like `AppTapEngine`. No pause/resume (D9). `excludedProcessObjects` and `targetUID` are `let`; a change means a new engine (make before break in T3).
- Pitfall: the exclusion list must contain Status Ring's own process objects, otherwise the per-app engines' output is tapped twice. Status Ring's own process object: the entry in `kAudioHardwarePropertyProcessObjectList` whose PID is `getpid()`; it may not exist before the first IO starts (D11, handled in T3).
- Prefer sharing over copying (review 18): if `AppTapEngine` can take a `CATapDescription` and a fixed-gain flag without changing its behavior, T2 may instead add an initializer there; then T2 also owns `AppTapEngine.swift` and must keep `AppAudioTests` and AC2 to AC5 of the 2026-11-25 plan green. Decide at the start of T2 and write the choice in Progress.
- Pitfall: `render` must stay real-time safe (no allocation, lock, log), like `AppTapEngine.render`.
- Proof: compiles in `./build-local.sh`; behavior is proven in CP3.

**T3 Store wiring (Status Ring).** Files: `DuoBar/Models/AppAudioStore.swift`.
- State: `@Published private(set) var master: String?`, `masterConnected: Bool`, `func setMaster(_ uid: String?)`, reload on the defaults observer like `appAudio`.
- `reconcile()`: pass `master` to `owner`; compute the master engine target with `masterEngineTarget`; build the exclusion list from `service` snapshot data (own PID, TascamVolume bundle, `loadMasterExclude()` prefixes on bundle ID and on the group's bundle ID, process objects of every app that has its own engine); start a new `MasterTapEngine` before stopping the old one when target or exclusion set changes; stop it when the target is nil.
- D9: no IO pause; the master engine runs while it has a target. D12 crossfade on every swap.
- The 1 s tick: include the master engine (`updateTickTimer` counts it); debug line `master target=<uid> in=<peak> out=<peak>`. The permission detector also applies to the master engine.
- `rebuildAll` / `rebuildDevice` / `stop()` also handle the master engine; `syncDeviceListeners` adds the master target to `inUse` (review 7).
- Reload (review 8): `reloadSettingsIfChanged` reloads `appAudioMaster` and `appAudioMasterExclude` first, independent of the early return on unchanged `appAudio`; the debug poll in `tick` compares them too.
- Raw process list (review 10): T3 reads `CAQuery` directly for the master (own object, TascamVolume, bundle-less processes); `AppAudioService.swift` stays unchanged.
- D10, D11, D12 live here: `masterFailed`, `masterZeroReads`, the post-start own-object re-check, the 300 ms debounce, debug lines `master dropped <reason>` and `master excluded=<n> own=<objectID>`.
- Rows refresh when only the master changes: the view reads `store.master` and `store.masterConnected` directly (`AppAudioRow` has no master field, review 17).
- Proof: `./run-tests.sh` green; CP3 live checks.

**T4 UI (Status Ring).** Files: `DuoBar/UI/AppVolumePanelView.swift`, every `DuoBar/*.lproj/Localizable.strings`, `DuoBarTests/PopoverRenderTests.swift` (new render test only), `DuoBarTests/LocalizationTests.swift` (only if new keys must be listed).
- Header block: under the title, an "All apps" row: label left, `Menu` right with "Off" plus `store.outputs`, checkmark on the current choice, label = "Off" or the device name or name + " (not connected)". Same font sizes as the rows (12 / 11.5).
- Row: the output `Menu` label becomes text (11 pt, secondary, `lineLimit(1)`, `truncationMode(.middle)`, max width about 120 pt so the slider keeps room) plus a small chevron, from `routeLabel` (T1). Under an active master: text = master name, `.disabled(true)`, `.help(localized("Set by All apps"))`.
- New strings: "All apps", "Set by All apps", "%@ (not connected)". "Off" and "Default" already exist in every `.lproj` (`en.lproj/Localizable.strings:7`, `:56`); do not add them again (review 16). Six `.lproj` folders exist (including `th`); add the new keys to all six even though `LocalizationTests` checks five. Add to every `.lproj` (English text where no translation is known is acceptable only if `LocalizationTests` allow it; otherwise translate).
- UI brief (unslop-ui, run the scan): reference = the panel itself and macOS Control Center's sound panel; color = existing popover palette, no new accent; type = system font as the whole popover uses (switching to Plus Jakarta Sans stays an open question from the 2026-11-25 plan); layout intent = master row reads as a section header above the list, rows gain a text label instead of an icon.
- Render test: render `AppVolumePanelView` with a fake store state (two apps, one routed, master Off) and (master on) to PNGs under `build/renders/`. If `AppAudioStore` cannot be faked without CoreAudio, extract the row and header into views that take plain values and render those.
- Proof: `./run-tests.sh` green, PNGs read by the lead, `python3 ~/.claude/skills/unslop-ui/scripts/devibe_scan.py DuoBar/UI/AppVolumePanelView.swift --severity high` exits 0.

**T5 TascamVolume resolver and test target.** Files: `~/Projects/apps/tascam-volume/Sources/TascamVolume/PerAppSettings.swift`, `Sources/TascamVolume/GainEngine.swift` (process sorting block, lines 120-200), `Sources/TascamVolume/CoreAudioHelpers.swift` (add `device(uid:)`, review 9), `Package.swift`, new `Tests/TascamVolumeTests/MasterTests.swift`, `README.md` (Per-app section).
- `PerAppSettings`: read `appAudioMaster`. Pure function `effectiveRoute(entryOutputUID:, master:, interfaceUID:, masterExists:) -> String?` and `masterAway(master:, interfaceUID:, masterExists:) -> Bool`.
- Guards (review 9): `interfaceIsDefault` and the key computation are skipped when `settings.isEmpty` (`GainEngine.swift:138-149`); with a master set they must run even with empty `appAudio`.
- D7 exclusion: a process stays in the main tap if it is self, matches `excludedBundlePrefixes` (after the `rekordboxOnKeys` filter, `Controller.swift:42`, `:488`) **or** matches Status Ring's `appAudioMasterExclude` (D4). Everything else goes to `routed`.
- Re-read (review 12): on `appAudioChanged`, call `CFPreferencesAppSynchronize` and read again after 0.3 s like `TascamHandoffMonitor.swift:73-76`.
- `GainEngine` sorting: D6, master == interface UID → treat every entry's `outputUID` as nil. D7, `masterAway` → every process that is not self and not in `excludedBundlePrefixes` goes to the `routed` branch (out of main tap and zone 2); its key in the signature so a master change rebuilds. Rebuild on `appAudioChanged` already exists; confirm it also fires when only `appAudioMaster` changes (Status Ring posts the same notification).
- Test target: `.testTarget(name: "TascamVolumeTests", dependencies: ["TascamVolume"])`; `@testable import TascamVolume` works for executable targets on macOS with Swift 5.9. If it does not link, move the pure functions to a small library target and record the deviation here.
- Idle sleep fix (added 2026-12-02, Jurek "Add to this build", from CP0 (c)): TascamVolume's sleep (`GainEngine.pause()`, only `AudioDeviceStop`) releases the taps' mute, so apps may play unscaled while it sleeps. Fix: default `idleSleepSeconds` becomes 0 (never sleep) in `Controller.swift:62` (T5 may touch that one line), README "Energy" rewritten: sleep is off by default because a stopped engine releases the mute (measured 2026-12-02 on BlackHole), opt-in with `defaults write com.jurek.tascamvolume idleSleepSeconds -int 300` and its known leak. An existing user value stays; note that in the README. Live re-check with the US-4x4 stays open (unverified until plugged in).
- Proof: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` green (plain `swift test` fails under the Command Line Tools, review 5); `./build.sh` green; `grep '"idleSleepSeconds": 0' Sources/TascamVolume/Controller.swift`.

## 4. Checkpoints

- **CP0 Toolchain, baseline and CoreAudio spike.** Run every command in the toolchain table on the unchanged code, record outputs in Progress. BlackHole 2ch is present (2026-12-02). Then a throwaway spike (subagent, Swift script under `/private/tmp`, not in the repo) proves with BlackHole as target and `afplay` as source: (a) a global muted tap excluding process X and a per-app muted tap on X coexist, X plays once; (b) two global muted taps alive at once during a make-before-break swap: no doubling heard as level rise on BlackHole above +3 dB; (c) a muted tap with its IO stopped keeps the source muted; (d) a global tap created before its own process object exists: does it capture its own output? Results with numbers in Progress. **If (a), (b) or (c) fail, stop and rewrite D2, D9 or D12 here before CP1.**
- **CP1 Model (T1) and TascamVolume (T5), parallel** (different repos, no shared file). Check: `./run-tests.sh AppAudioTests`, `swift test` in tascam-volume, red-green on two ACs (see Proof). Commit each repo.
- **CP2 Engine and store (T2, then T3).** T3 waits for T2 (uses its type). Check: full `./run-tests.sh`, `./build-local.sh` installs and starts, AC3, AC4, AC5, AC10 live via the BlackHole procedure. Commit.
- **CP3 UI (T4).** Check: tests, render PNGs, unslop scan, live popover screenshot (see Proof), AC1, AC2, AC6, AC11. Commit, bump `VERSION` to 2.2.0, README.
- **CP4 Install and live call.** Install TascamVolume (`./install.sh`) and Status Ring. AC8 and AC9 live only if the US-4x4 is plugged in; otherwise mark them "unverified (no US-4x4)". AC12 needs Jurek on a WhatsApp call: write a short call checklist for him in Progress and ask; until he reports, AC12 stays "unverified". Push both repos.

## 5. How to run it

- Read the whole plan first. You are the lead: you write no code; tasks go to subagents.
- Per checkpoint, hand parallel tasks to subagents in waves of at most 2, each with `model: "sonnet"`.
- Each brief names its task, its files and only those, the bar (the task's proof), an output path `plans/reports/M-T<n>.md` it writes after its first solid finding and appends to, and the report format: PASS, ISSUES or BLOCKED, each with evidence (path, command output, screenshot). Subagents run no git. No Claude attribution anywhere.
- Only the lead runs checks, commits (no Co-Authored-By or other Claude line) and updates Progress.
- Something unplanned comes up: write it into this plan before anyone builds it.
- Context: do not stop for context. The session compacts itself and Progress is the memory: after a compaction, re-read Progress before the next step. Give each verifiable step (build, verify, push) to a subagent so the lead stays lean; any agent may spawn its own subagents for verifiable subtasks, reports short with evidence paths.
- Two failed fixes resting on the same assumption: stop, name the assumption, find an observation that could refute it.
- Last step: commit and push both repos (`git push` in status-ring and tascam-volume).

## 6. Proof

### Verification toolchain

| Tool | Command | Binary | Baseline (CP0) |
|---|---|---|---|
| Status Ring tests | `./run-tests.sh` | `/usr/bin/xcodebuild` with `/Applications/Xcode.app` | all green on 2.1.1 |
| Status Ring build and install | `./build-local.sh` | `swiftc`, `codesign` | installs to `/Applications/StatusRing.app`, starts |
| TascamVolume tests | `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` (after T5 adds the target; baseline: `swift build`) | `swift` from Xcode | builds |
| TascamVolume build | `./build.sh` | `swift`, `codesign` | builds |
| Audio app list | `/Applications/StatusRing.app/Contents/MacOS/* --list-audio-apps` | the app | prints groups |
| Settings read-back | `defaults read com.jurek.statusring appAudio`, `... appAudioMaster`, `defaults export com.jurek.statusring -` | `defaults` | prints |
| Debug log | `defaults write com.jurek.statusring appAudioDebug -bool true`, then `log stream --predicate 'subsystem == "com.jurek.statusring" AND category == "appAudio"' --style compact` | `log` | lines appear |
| Test signal | `afplay /System/Library/Sounds/Submarine.aiff` in a loop, or `say -o` a long file then `afplay` | `afplay` | plays |
| Signal on BlackHole | `ffmpeg -f avfoundation -i ":BlackHole 2ch" -t 3 -af volumedetect -f null - 2>&1 \| grep mean_volume` | `/opt/homebrew/bin/ffmpeg` | baseline with master Off: no signal (mean below -80 dB or `-inf`) |
| CPU | `top -l 2 -stats pid,cpu -pid $(pgrep -x StatusRing)` | `top` | under 1 % idle |
| UI scan | `python3 ~/.claude/skills/unslop-ui/scripts/devibe_scan.py DuoBar/UI/AppVolumePanelView.swift --severity high` | python3 | exit code recorded |
| Live screenshot | `screencapture -x -R <rect> build/renders/live-<n>.png` after opening the popover by clicking the menu bar item (computer-use or Jurek) | `screencapture` | works |

Notes: `afplay` has no bundle ID; its group is the responsible app (Terminal or VS Code). That is fine for the master engine (global tap). For per-app ACs (AC4, AC5) set the entry on the bundle ID `--list-audio-apps` shows for it. Microphone and system audio recording permission prompts may appear for ffmpeg on first use; if blocked, ask Jurek to allow, do not swap in a weaker check.

### Per criterion

| AC | Test | Red change (make, see red, undo with the exact reverse edit) |
|---|---|---|
| AC1 | `AppAudioTests.testRouteLabel*` | in `routeLabel`, return default for every routed setting |
| AC2 | read-back `defaults read ... appAudioMaster` after picking in the live popover; `testMasterRoundTrip` | `saveMaster` writes to a different key |
| AC3 | BlackHole procedure: master = BlackHole, signal playing, `mean_volume` above -50 dB; master Off, below -80 dB. Original output silent: debug log shows the master tap's input peak > 0 (proves the process is tapped, hence muted); Jurek confirms by ear once in CP4 (review 14) | `masterEngineTarget` returns nil always |
| AC4 | `defaults export` diff before set and after Off: empty | `setMaster` also clears every `outputUID` |
| AC5 | debug log ratio 0.30 ±0.02 with master on | T3 passes gain 1 to retargeted per-app engines (live only, review 19) |
| AC6 | `testRouteLabelOverridden` + render PNG with master on | `routeLabel` returns `overridden: false` |
| AC7 | `testOwnershipMasterMissingFallsBack`, `testMasterEngineTargetMissing` | drop the `deviceExists(master)` check |
| AC8 | `MasterTests.testMasterIsInterfaceClearsRoutes` | `effectiveRoute` ignores the master |
| AC9 | `MasterTests.testMasterAwayRoutesEverything` | `masterAway` returns false |
| AC10 | master on, nothing playing 10 s: `top` under 1 %; master Off: no `master` debug line | n/a (measurement) |
| AC13 | live fail-safe check, see AC13 | skip the drop in D10 (live only) |
| AC14 | debug log exclusion line plus BlackHole level over 30 s | remove own PID from `masterExclusion` (unit test `testMasterExclusionSkipsOwnPID` turns red) |
| AC11 | full `./run-tests.sh`, live: move a per-app slider, mute, change a per-app output, switch default output | n/a (regression) |
| AC12 | Jurek's live WhatsApp call, checklist in Progress | n/a (manual) |

### Whole build

- Both test suites green, both apps build and install, unslop scan exit 0.
- Before each commit, the lead reads the changed files themselves, never only the subagent report.
- Before done: use App Volume through the menu bar as Jurek would: set a route, set the master, play audio, set Off, quit Status Ring (`kill -9`) and confirm every app plays on its original output again (fail-safe, private taps die with the process).
- Any check that could not run is "unverified", which blocks done; AC8, AC9 (no US-4x4) and AC12 (needs a call) may stay unverified only if Progress says so and Jurek is told.

## 7. Progress

**CP0 (2026-12-02) done.** Baseline PASS (`plans/reports/M-CP0-baseline.md`): 343 tests green (6 skipped), `build-local.sh` installs 2.1.1 and starts, `--list-audio-apps` prints 15 groups, `appAudio` empty, `appAudioMaster` absent, TascamVolume `swift build` and `./build.sh` green (build.sh does not install), debug heartbeat lines appear, BlackHole idle -91.0 dB, StatusRing CPU 0.0 %, unslop scan exit 0. US-4x4 not connected today.
Spike (`plans/reports/M-CP0-spike.md`, code `/private/tmp/sr-spike/spike.swift`): (a) PASS, global tap excluding X plus per-app tap on X: 0.00 dB difference. (b) FAIL as defined, +5.68 dB during two-tap overlap, original muted throughout, no gap: fixed by the crossfade in D12. (c) FAIL, stopped IO releases the mute (original back at -47.05 dB, three variants): D9 rewritten, pending Jurek. (d) own output captured without exclusion; own object exists from the first HAL call: D11 updated.
Side finding, outside this plan: TascamVolume's idle sleep (`GainEngine.pause()`, only `AudioDeviceStop`) rests on the same disproven claim, so apps may play unscaled while TascamVolume sleeps. Jurek added the fix to T5 (default idle sleep off). D9 decided: IO always runs.
CP1 attempt 1 (17:2x): T1 and T5 agents died on the Sonnet 5-hour limit (resets 21:20) before changing any file. Resumed by message, both finished.
**CP1 done (2026-12-02).** T1 PASS (`plans/reports/M-T1.md`): `owner` gains `master`, `bundleID`, `masterExcludePrefixes` (defaults keep old callers), `masterEngineTarget`, `routeLabel` -> `RouteLabel{kind, overridden}`, `masterExclusion([MasterProcess], ...)`; full suite 362 tests, 0 failures, 6 skipped (lead re-ran). Red-green AC1 (3 routeLabel tests red, exit 65, reverse edit green) and AC7 (3 tests red, green after undo). T5 PASS (`plans/reports/M-T5.md`): resolver, D6/D7 sorting before per-app taps (no double tap), master in rebuild signature, `CA.device(uid:)`, test target 6/6 green (lead re-ran), `./build.sh` green, idle sleep default 0, README Energy and master paragraph. Red-green AC8 and AC9 done. Nit accepted: TascamVolume matches `appAudioMasterExclude` on the process bundle only, not the group (only DJ/DAW helpers with foreign bundle IDs differ). Commits: tascam-volume `c10ac78`, status-ring next commit. Note for T3: `run-tests.sh` exits 1 silently on a compile error; read `build/xctest.log`.

**CP2 done (2026-12-02/03).** T2 PASS (`M-T2.md`): copy, not share; crossfade swap measured +0.3 dB max vs single engine. T3 PASS (`M-T3.md`) after two lead changes: (1) debounce only for removals, added objects rebuild at once; (2) D13 output-capable check plus debug fault injection. Live (`M-CP2-live.md`): AC3 PASS (-53.1 dB on, -91.0 off; absolute level limited by BlackHole volume 0.5 and -18 dB sine), AC4 PASS (export identical), AC5 PASS (ratio 0.30, -10.4 dB), AC10 PASS (0.0 % CPU idle, no master line when Off), AC14 PASS (own=182 excluded, flat over 30 s), added-process rebuild PASS (no +6 dB in 133 bins). AC13 PASS after D13: `master dropped start-failed debug fault injection`, source unmuted 3 s later; microphone as master starts no engine. Open watch item: one unreproduced wedge in T3's first D13 run (source -91 dB, BlackHole capture hung until StatusRing relaunch); CP4 final check watches for an app left muted.
**T4 done.** PASS (`M-T4.md`): All apps header, text route labels, suffix "(not connected)" never truncates (lead review fix), 3 keys in 6 lproj + requiredKeys, render PNGs `build/renders/AppVolume-master-{off,on,missing}-{light,dark}.png` read by lead, unslop scan 0 findings. Suite 363 green (lead re-ran).

**CP3 (2026-12-03).** README: All apps paragraph under "What it does", notes on `appAudioMaster`, exclusion list, D8 system sounds, always-on energy cost and off switch, call echo risk under "Known quirks"; no dashes. `VERSION` 2.2.0, `build-local.sh` installs 2.2.0 (Info.plist read back), app running. Live popover screenshot (AC2 by click, AC6 live, AC11 click-through): **unverified**, no computer-use in this session; renders cover layout; needs Jurek's click-through below.
**CP4 (2026-12-03).** TascamVolume installed (`./install.sh`, running). AC8, AC9 live: **unverified (no US-4x4)**, unit tests green. Final fail-safe: mute-proof source on BlackHole -53.1 dB alone, -53.1 dB with master tapping it (`master target=BlackHole2ch_UID ... in=0.125`), -53.1 dB right after `kill -9 StatusRing` (no stuck mute); relaunched, master deleted, debug off.
**Open for Jurek (AC12 and click-through):**
1. Open App Volume: first row "All apps" = Off; each row shows its output as text.
2. Pick "MacBook Air Speakers" under All apps: rows turn grey, hover one row menu shows "Set by All apps". Play music: it comes from the speakers.
3. WhatsApp call: the other person's voice on the MacBook speakers; switch All apps to "soundcore P31i": voice moves to the headphones within a second; no crackle. Ask the other person whether they hear their own voice (echo) while the speakers are the target.
4. All apps = Off: WhatsApp goes back to its own route, music back to its own output.
5. If echo shows up in step 3: decide on a per-app "keep out of All apps" toggle (prior art, SoundSource exempts calls); write it here first.


## Review findings

Review by a fresh Sonnet agent, 2026-12-02, full text `plans/reports/plan-review-master.md` (23 findings). All high and medium findings are folded into the plan:

| # | Sev | Finding | Where it went |
|---|---|---|---|
| 1 | high | Master tap may capture Status Ring's own output; no rebuild trigger | D11, CP0 spike (d), AC14 |
| 2 | high | D9 wake built on `audioApps` misses bundle-less processes; no backstop | D9 (raw list, 10 s backstop while paused) |
| 3 | high | Master failure or denied permission could mute the Mac | D10, AC13 |
| 4 | high | D6 ignored whether the US-4x4 is the default | D6, T1 `masterEngineTarget` |
| 5 | high | `swift test` needs Xcode's DEVELOPER_DIR | T5 proof, toolchain table |
| 6 | high | Exclusion not in `owner`, lists differ between apps | D4, T1, T5 |
| 7 | med | Master target has no device listeners | T3 |
| 8 | med | `appAudioMaster` reload path | T3 |
| 9 | med | TascamVolume guards skip when `appAudio` empty; no UID lookup | T5 |
| 10 | med | Raw process list not exposed | T3 reads CAQuery directly |
| 11 | med | Coexistence and doubling unproven | CP0 spike, D12 |
| 12 | med | No ordering for master switch with TascamVolume | T5 re-read after 0.3 s; brief overlap accepted like today |
| 13 | med | AC10 not reachable with silent streams | AC10 clean state, D9 note |
| 14 | med | AC3 second half unmeasured | AC3 proof row |
| 15 | med | Exclusion logic untested | T1 pure function |
| 16 | med | "Off", "Default" already exist; six lproj | T4 |
| 17 | med | Rows refresh on master change | T3 |
| 18 | low | Copying real-time code | T2 option to share |
| 19-23 | low | Live-only red changes, verified commands, PreferenceKeys, README owners, empty section | noted; lead owns both READMEs, `VERSION`; T1 uses a `static let` in `AppAudioSettingsStore` |
