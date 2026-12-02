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
- D4 Master exclusion list: `appAudioMasterExclude` (array of bundle ID prefixes), default `["com.native-instruments.", "com.ableton.live", "com.pioneerdj."]`. DJ and DAW apps keep their own device path. Editable with `defaults write`.
- D5 Master device not connected: the master acts as Off (per-app routes apply), the saved value stays and applies again when the device returns. The picker shows the saved name with "(not connected)".
- D6 Master = the TascamVolume handoff device (US-4x4) while the handoff is active: no master engine (TascamVolume's main tap already plays every app on the interface). Every app follows the default; apps with volume or mute go `.tascam` as today. TascamVolume treats every entry's `outputUID` as nil while this is the case.
- D7 Master = another device while the US-4x4 is the default output and TascamVolume runs: TascamVolume keeps excluded apps (its `excludedBundlePrefixes`) and its own process on its path, and puts **every other process** out of its main tap and zone 2 (like a routed app today, `GainEngine.swift:173-177`), because Status Ring's master engine plays them.
- D8 System sounds (`systemsoundserverd`) follow the master. Accepted, written in the README.
- D9 Energy (STANDARD.md section 12): the master engine stops its IO while none of the processes it covers has `kAudioProcessPropertyIsRunningOutput` on; the tap stays and keeps the originals muted (TascamVolume proves this holds, README "Energy"). It starts IO again from the existing `IsRunningOutput` listeners in `AppAudioService`. No new timer.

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
- AC10 Energy: with the master on and nothing playing for 10 s, the master engine's IO is stopped (debug log `master io=stopped`), and `top -l 2 -stats pid,cpu -pid <StatusRing PID>` shows under 1 % CPU.
- AC11 Normal use: per-app slider, mute, per-app output menu, master volume slider, output and input switching, popover open and close all still work; all existing tests pass.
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
| `DuoBar/Services/AppAudioService.swift` | 98-143, 174-197 | Process list and `IsRunningOutput` listeners, snapshot with PIDs and process objects. The master engine's exclusion list and IO wake come from here. |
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
- Tests: master off = old behavior (every existing ownership test unchanged); master on, route-only entry → untouched; master on, 30 % entry → statusRing(master); master missing → old behavior (AC7); master == handoff device active → tascam / untouched (D6); `masterEngineTarget` for: off, missing, handoff device active, handoff device inactive, other device; label cases for AC1 and AC6; master key round trip and default exclusion list.
- Pitfall: `owner` is called by `AppAudioStore.reconcile` (T3); keep a default `master: String? = nil` so the store still compiles before T3 lands.
- Proof: `./run-tests.sh AppAudioTests` green.

**T2 Master engine (Status Ring).** Files: new `DuoBar/Services/MasterTapEngine.swift` only.
- Copy `AppTapEngine` (aggregate description, buffer 512, `setInterfaceInputs(on: false)`, `render`, gain ramp). Differences: `CATapDescription(stereoGlobalTapButExcludeProcesses: excluded)`, name "Status Ring master", gain fixed 1 (no per-app gain), `pauseIO()` stops the IOProc and keeps tap and aggregate (D9), `resumeIO()` restarts it, `isIORunning`, `peaks` like `AppTapEngine`. `excludedProcessObjects` and `targetUID` are `let`; a change means a new engine (make before break in T3).
- Pitfall: the exclusion list must contain Status Ring's own process objects, otherwise the per-app engines' output is tapped twice. Status Ring's own process object: the entry in `kAudioHardwarePropertyProcessObjectList` whose PID is `getpid()`.
- Pitfall: `render` must stay real-time safe (no allocation, lock, log), like `AppTapEngine.render`.
- Proof: compiles in `./build-local.sh`; behavior is proven in CP3.

**T3 Store wiring (Status Ring).** Files: `DuoBar/Models/AppAudioStore.swift`.
- State: `@Published private(set) var master: String?`, `masterConnected: Bool`, `func setMaster(_ uid: String?)`, reload on the defaults observer like `appAudio`.
- `reconcile()`: pass `master` to `owner`; compute the master engine target with `masterEngineTarget`; build the exclusion list from `service` snapshot data (own PID, TascamVolume bundle, `loadMasterExclude()` prefixes on bundle ID and on the group's bundle ID, process objects of every app that has its own engine); start a new `MasterTapEngine` before stopping the old one when target or exclusion set changes; stop it when the target is nil.
- D9: after every `service.onChange`, if the master engine exists: any covered process playing → `resumeIO()`, none → `pauseIO()`. Covered = every process object not in the exclusion list.
- The 1 s tick: include the master engine (`updateTickTimer` counts it); debug line `master target=<uid> io=<running|stopped> in=<peak> out=<peak>`. The permission detector also applies to the master engine.
- `rebuildAll` / `rebuildDevice` / `stop()` also handle the master engine.
- Proof: `./run-tests.sh` green; CP3 live checks.

**T4 UI (Status Ring).** Files: `DuoBar/UI/AppVolumePanelView.swift`, every `DuoBar/*.lproj/Localizable.strings`, `DuoBarTests/PopoverRenderTests.swift` (new render test only), `DuoBarTests/LocalizationTests.swift` (only if new keys must be listed).
- Header block: under the title, an "All apps" row: label left, `Menu` right with "Off" plus `store.outputs`, checkmark on the current choice, label = "Off" or the device name or name + " (not connected)". Same font sizes as the rows (12 / 11.5).
- Row: the output `Menu` label becomes text (11 pt, secondary, `lineLimit(1)`, `truncationMode(.middle)`, max width about 120 pt so the slider keeps room) plus a small chevron, from `routeLabel` (T1). Under an active master: text = master name, `.disabled(true)`, `.help(localized("Set by All apps"))`.
- New strings: "All apps", "Off", "Default", "Set by All apps", "%@ (not connected)". Add to every `.lproj` (English text where no translation is known is acceptable only if `LocalizationTests` allow it; otherwise translate).
- UI brief (unslop-ui, run the scan): reference = the panel itself and macOS Control Center's sound panel; color = existing popover palette, no new accent; type = system font as the whole popover uses (switching to Plus Jakarta Sans stays an open question from the 2026-11-25 plan); layout intent = master row reads as a section header above the list, rows gain a text label instead of an icon.
- Render test: render `AppVolumePanelView` with a fake store state (two apps, one routed, master Off) and (master on) to PNGs under `build/renders/`. If `AppAudioStore` cannot be faked without CoreAudio, extract the row and header into views that take plain values and render those.
- Proof: `./run-tests.sh` green, PNGs read by the lead, `python3 ~/.claude/skills/unslop-ui/scripts/devibe_scan.py DuoBar/UI/AppVolumePanelView.swift --severity high` exits 0.

**T5 TascamVolume resolver and test target.** Files: `~/Projects/apps/tascam-volume/Sources/TascamVolume/PerAppSettings.swift`, `Sources/TascamVolume/GainEngine.swift` (process sorting block only, lines 120-200), `Package.swift`, new `Tests/TascamVolumeTests/MasterTests.swift`, `README.md` (Per-app section).
- `PerAppSettings`: read `appAudioMaster`. Pure function `effectiveRoute(entryOutputUID:, master:, interfaceUID:, masterExists:) -> String?` and `masterAway(master:, interfaceUID:, masterExists:) -> Bool`.
- `GainEngine` sorting: D6, master == interface UID → treat every entry's `outputUID` as nil. D7, `masterAway` → every process that is not self and not in `excludedBundlePrefixes` goes to the `routed` branch (out of main tap and zone 2); its key in the signature so a master change rebuilds. Rebuild on `appAudioChanged` already exists; confirm it also fires when only `appAudioMaster` changes (Status Ring posts the same notification).
- Test target: `.testTarget(name: "TascamVolumeTests", dependencies: ["TascamVolume"])`; `@testable import TascamVolume` works for executable targets on macOS with Swift 5.9. If it does not link, move the pure functions to a small library target and record the deviation here.
- Proof: `swift test` green; `./build.sh` green.

## 4. Checkpoints

- **CP0 Toolchain and baseline.** Run every command in the toolchain table on the unchanged code, record outputs in Progress. Make sure BlackHole 2ch is present (it is, 2026-12-02). Read `research/prior-art.md`; if it changes a decision in section 1, write the change into this plan and tell Jurek before CP1.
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
| TascamVolume tests | `swift test` (after T5 adds the target; baseline: `swift build`) | `swift` | builds |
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
| AC3 | BlackHole procedure: master = BlackHole, signal playing, `mean_volume` above -50 dB; master Off, below -80 dB | `masterEngineTarget` returns nil always |
| AC4 | `defaults export` diff before set and after Off: empty | `setMaster` also clears every `outputUID` |
| AC5 | debug log ratio 0.30 ±0.02 with master on | T3 passes gain 1 to retargeted per-app engines |
| AC6 | `testRouteLabelOverridden` + render PNG with master on | `routeLabel` returns `overridden: false` |
| AC7 | `testOwnershipMasterMissingFallsBack`, `testMasterEngineTargetMissing` | drop the `deviceExists(master)` check |
| AC8 | `MasterTests.testMasterIsInterfaceClearsRoutes` | `effectiveRoute` ignores the master |
| AC9 | `MasterTests.testMasterAwayRoutesEverything` | `masterAway` returns false |
| AC10 | debug log `io=stopped` after 10 s silence, `top` under 1 % | `pauseIO()` call removed |
| AC11 | full `./run-tests.sh`, live: move a per-app slider, mute, change a per-app output, switch default output | n/a (regression) |
| AC12 | Jurek's live WhatsApp call, checklist in Progress | n/a (manual) |

### Whole build

- Both test suites green, both apps build and install, unslop scan exit 0.
- Before each commit, the lead reads the changed files themselves, never only the subagent report.
- Before done: use App Volume through the menu bar as Jurek would: set a route, set the master, play audio, set Off, quit Status Ring (`kill -9`) and confirm every app plays on its original output again (fail-safe, private taps die with the process).
- Any check that could not run is "unverified", which blocks done; AC8, AC9 (no US-4x4) and AC12 (needs a call) may stay unverified only if Progress says so and Jurek is told.

## 7. Progress

(empty; the running session records CP results and evidence here)

## Review findings

(filled after the plan review)
