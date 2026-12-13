# Instant Hotspot in the Wi-Fi panel

Status Ring 2.3.1 -> 2.4.0. Planned 2026-12-13. macOS 27.2.1, iPhone 13 "J Dog" on the same Apple Account.

## 1. Goal and done

**User story:** As Jurek, I open the Wi-Fi panel of Status Ring and see my iPhone under "Personal Hotspot" even when its hotspot is off, with signal, network type and battery. One click turns the hotspot on and joins it, without a password, like the macOS Wi-Fi menu.

**Acceptance criteria**

- AC1 Mac on another Wi-Fi or on none: within 5 s of opening the panel the iPhone is listed under "Personal Hotspot" with name, signal bars, network type ("5G") and battery percent.
- AC2 Click on the row: spinner, then the Mac is on the hotspot without a password prompt. Read back: `ipconfig getsummary en0 | grep IsExpensive` says TRUE, `ipconfig getifaddr en0` starts with `172.20.10.`, ring glyph shows the chain link.
- AC3 While joined there is exactly one row for the phone: checkmark plus signal, type and battery. It does not appear again under "Nearby Networks".
- AC4 Failure (phone out of reach, hotspot refused, network never appears, timeout): the row returns to normal, one short error line shows, nothing hangs, the earlier Wi-Fi is not disconnected before the hotspot network was found.
- AC5 Browsing runs only while the Wi-Fi panel is open (or until a started join ends). No new repeating timer.
- AC6 API missing (class or selector gone): no iPhone rows, the rest of the panel works as in 2.3.1, no crash.
- AC7 The hotspot password is never logged, stored, published in UI state or passed as a process argument. The `SFRemoteHotspotInfo` object and the `userInfo` of its error are never logged either.
- AC8 `./run-tests.sh` green (baseline 413 tests, 6 skipped) plus the new tests in section 6.

**Not in scope:** automatic joining when Wi-Fi is lost, turning the phone's hotspot off, nearby phones in the ring glyph.

**Decisions**

- D1 API: private `SFRemoteHotspotSession` from `Sharing.framework`, loaded with `dlopen` and `NSClassFromString`. Browsing works without entitlement (proven, `plans/reports/spike-instant-hotspot/browse-output.txt`).
- D2 Connect: `enableRemoteHotspotForDevice:withCompletionHandler:` with a block `(AnyObject?, AnyObject?)` = `(SFRemoteHotspotInfo, NSError)`. Type the handler as `@convention(block) (AnyObject?, AnyObject?) -> Void` and pass it with `unsafeBitCast(handler, to: AnyObject.self)`; a plain Swift closure is not an Objective-C block and crashes. Keep a strong reference to the handler until it was called, and to the delegate as long as the session lives. Reason and alternative: `research/prior-art.md`, section "Instant Hotspot".
- D3 Join: CoreWLAN `scanForNetworks(withName:)`, up to 10 attempts with 2 s between them (macOS allows one live scan per 10 s and app, see Progress), then `associate(to:password:)`. Never `networksetup` (AC7). One-shot waits, no repeating timer. The joiner owns this scan retry. It checks a cancel flag before every scan and right before `associate`, and the time limit sets that flag: after the UI showed a failure the Mac must not join anyway. An `associate` call already running cannot be cancelled; if it succeeds late, refresh the network status so the UI shows the truth.
- D4 The controller owns the enable retry: a second try only when the first returned an error (the Bluetooth link to the phone can fail on the first try). Limits: enable phase 35 s in total (a family phone may ask its owner first), join phase 25 s, so 60 s at most.
- D5 Check `responds(to:)` before every private access: the session selectors (`setDelegate:`, `startBrowsing`, `stopBrowsing`, the enable call) and every key read with `value(forKey:)`: an unknown key raises an Objective-C exception that Swift cannot catch and the app would crash.
- D6 Network type label from a fixed table in our code (1 1x, 2 GPRS, 3 EDGE, 4 3G, 5 HSDPA, 6 4G, 7 LTE, 8 5G; anything else: no label). Source: `labels-output.txt` in the spike folder. Bars clamp to 0...4, battery outside 0...100 is dropped.
- D7 The joined phone is recognised by `network.hotspot == .wifi` and SSID equal to the device name, both compared after `precomposedStringWithCanonicalMapping`. Rows use `deviceIdentifier` as ID (spike: non-empty String; if it is missing, use the object identity, never the name); two phones with the same name stay two rows. If the SSID is hidden (no Location permission), keep the 2.3.1 behaviour.
- D8 UI reference: the hotspot row of the macOS Wi-Fi menu. Existing row layout, type sizes and colours of `NearbyWiFiView.swift`; chain link at the left, then at the right bars (SF Symbol `cellularbars` with `variableValue`), type label, battery symbol with percent. No new colours. Detail texts `.secondary`.
- D9 Energy: `start()` on panel appear, `stop()` on disappear; a join in flight delays `stopBrowsing` until it ends (the XPC connection dies otherwise). Also stop when Wi-Fi is switched off.
- D10 One connection change at a time: while a hotspot join runs, all network rows and Refresh are disabled; `joinHotspot` refuses while `NearbyWiFiController.isBusy`. One `CoreWLANNearbyWiFiProvider` instance serves both protocols, otherwise scan and join run on two queues.
- D11 After a successful join the state stays `success(id)` and the row shows the checkmark until `network.hotspot == .wifi` arrives, so it does not flicker back.
- D12 No macOS version gate and no kill switch (review finding 13, declined): the selector checks of D5 already hide the feature when the API goes away, a version gate would switch it off with every macOS update, and nothing runs while the panel is closed.

## 2. Read first

- `CLAUDE.md` (repo): traps, `--no-install`, popover height is fixed at open.
- `~/Projects/apps/app-standard/STANDARD.md` section 12 (energy); `UPDATES.md`, "Release flow".
- `research/prior-art.md`, section "Instant Hotspot (2026-12-13)".
- `plans/reports/spike-instant-hotspot/browse.swift`: working session and delegate code. The delegate selector is `session:updatedFoundDevices:`; it fires **off the main thread**.
- `DuoBar/Models/NearbyWiFi.swift`: `NearbyWiFiSections` (2.3.1), `NearbyWiFiProviding`, `NearbyWiFiController` (generation counter, states): copy its shape.
- `DuoBar/Services/NearbyWiFiService.swift`: serial queue, scan, `associate`.
- `DuoBar/UI/NearbyWiFiView.swift`: `sections`, `sectionHeader`, `networkButton(_:isHotspot:)`, `.task`.
- `DuoBar/Models/SystemStatusStore.swift:52-75` (provider injection), `:252` (`setWiFiPower`), `:340-375` (Bluetooth panel start/stop and pending watchdog: the pattern to copy), `:405-422` (scan and join).
- `DuoBar/Services/NetworkService.swift`, `resolvedHotspot`.
- `DuoBarTests/NearbyWiFiTests.swift:326` (`TestNearbyWiFiProvider`), `DuoBarTests/LocalizationTests.swift` (`requiredKeys` must exist in en, ru, uk, zh-Hans, zh-Hant; add the new keys there; th is not checked and already incomplete).
- License: MIT code (Combo, caffeine) may be reused, then add its notice to `NOTICE`. No code from DynamicNotch (GPL-3).
- Uses of what changes: `NearbyWiFiPanelView` is created only in `StatusPopoverView.swift:488`; `NearbyWiFiSections` is used only by that view and its tests. New files are picked up by both builds (`find` in `build-local.sh`, synchronized folders in the Xcode project).
- Live systems: none. GitHub release at the end.

## 3. Tasks

**CP0, lead-only**
- T0.1 Toolchain baseline: every command of the table in section 6 on unchanged code.
- T0.2 Connect spike `plans/reports/spike-instant-hotspot/connect.swift`, built as a signed bundle (copy `plans/reports/spike-bluetooth/build.sh` and `Info.plist`). **This cuts the Mac's internet, and the session itself may be running over this hotspot.** Ask Jurek for a go first, best while a second known Wi-Fi is available. The script runs on its own in the background and writes every step to `connect-output.txt`: note the current SSID, leave it (`CWInterface.disassociate()`), browse, enable, print which argument has which class, error, channel and "password: yes/no" (never the value), scan, associate, read back SSID and IP. A fallback at 90 s, also on error: if there is no IP, `networksetup -setairportpower en0 off`, 2 s, `on`, which rejoins known networks.
- T0.2b Run the browse part from the same signed bundle, opened with `open`, not from the terminal: permissions can differ there. Note any permission prompt.
- T0.3 In the same run note: time until the phone shows up, time until joined, whether the first enable attempt worked, whether SSID equals `deviceName`. Put the numbers into D3, D4 and D7.
- If enable is refused without an entitlement: stop and ask Jurek. The smaller version is the list without joining (AC1, AC3, AC5 to AC7), where a row click then opens Wi-Fi Settings.

**CP1, two agents in parallel (separate files)**
- T1.1 Model, agent A: new `DuoBar/Models/InstantHotspot.swift`, new `DuoBarTests/InstantHotspotTests.swift`. `InstantHotspotDevice` (id, name, battery, bars, networkType, label), protocol `InstantHotspotProviding` (`start(onDevices:)`, `stop()`, `enable(deviceID:) async throws -> HotspotCredentials`), protocol `HotspotNetworkJoining` (`join(ssid:password:) async throws`), `InstantHotspotController` (`@MainActor`, states idle, joining(id), failure(message); start, stop with deferral, join with retry, time limit and generation counter), pure `HotspotSections.build(networks:devices:currentIsHotspot:currentSSID:)`, which calls the existing `NearbyWiFiSections.split` (keep that type and its three tests). `HotspotCredentials` hides the password in `description`, `debugDescription` and `customMirror`. Delays are injected so tests do not wait.
- T1.2 Service, agent B: new `DuoBar/Services/InstantHotspotService.swift` (implements `InstantHotspotProviding`, hops to main, holds the raw devices by ID, keeps the completion block alive, resumes its continuation exactly once, takes an injectable session factory), new `DuoBarTests/InstantHotspotServiceTests.swift`, `DuoBar/Services/NearbyWiFiService.swift` (implements `HotspotNetworkJoining` on the existing serial queue, so a scan and a join never overlap).
- The lead first writes the shared types into a new file `DuoBar/Models/InstantHotspotTypes.swift` and **commits it**, because worktrees branch from HEAD: both protocols, `InstantHotspotDevice` (`id: String, name: String, battery: Int?, bars: Int?, networkType: Int`), `HotspotCredentials` (`ssid: String, password: String`), `InstantHotspotError` (`unavailable, deviceGone, enableFailed, networkNotFound, joinFailed, timedOut, cancelled`). Neither agent edits that file.
- Each agent compiles and runs its own test class in its worktree (one at a time). The lead copies A, then B into main and runs the full suite.

**CP2, one agent (waits for CP1, uses its types)**
- T2.1 Wiring and UI: `DuoBar/Models/SystemStatusStore.swift` (controller with injectable provider, `startHotspotBrowsing`, `stopHotspotBrowsing`, `joinHotspot`; after success `networkService.refresh()` and a rescan; stop on Wi-Fi off), `DuoBar/UI/NearbyWiFiView.swift` (appear and disappear hooks, section from `HotspotSections`, row details, spinner, error line, accessibility value such as "5G, 2 of 4 bars, battery 75 percent"), new texts in all `DuoBar/*.lproj/Localizable.strings` as `LocalizationTests` requires. The hotspot rows stay outside the scroll view. Same agent: `DuoBarTests/LocalizationTests.swift` (`requiredKeys`) and `DuoBarTests/NearbyWiFiTests.swift` if D10 needs a test there.

**CP3, lead**
- T3.1 `VERSION` 2.4.0, README (feature, energy, private API in "Known quirks": rows simply stay away if macOS drops it), `CLAUDE.md` (file map, trap: no `stopBrowsing` during a join, test count), `NOTICE` if code was reused.

## 4. Checkpoints

- **CP0** Toolchain green; connect spike joined the hotspot from a signed bundle; D2, D3, D4, D7 final. Check: `connect-output.txt`.
- **CP1** Model and service compile and are tested; the app looks unchanged. Check: `./run-tests.sh`, `./build-local.sh --no-install`.
- **CP2** Feature works in the installed app. Check: AC1 to AC7 live.
- **CP3** Released. Check: `check.py`, release v2.4.0 visible, installed version 2.4.0.

One at a time: run the check, commit, write result and evidence into Progress, then start the next.

## 5. How to run it

- Read the whole plan first. You are the lead: you write no code except CP0, the shared protocols of CP1 and CP3.
- Subagents with `model: "sonnet"`; the two CP1 agents get `isolation: "worktree"`. Each brief names its task, its files and only those, its acceptance criteria, the report path `plans/reports/H-<task>.md` (written after the first solid finding) and the format PASS, ISSUES or BLOCKED with evidence. Agents run no git, do not install the app and do not touch the Wi-Fi connection.
- Only the lead runs checks, commits (no Claude attribution line) and updates Progress.
- Anything unplanned goes into this plan before anyone builds it.
- Check `memory_pressure | tail -1` before builds and tests, one at a time.
- Joining or leaving a network always needs Jurek's go in the chat first, bundled into one live session in CP0 and one in CP2.
- Do not steer the popover with blind coordinate clicks: on 2026-12-13 two landed in a Notion window behind it. Click only the Status Ring glyph and, after a screenshot, a visible popover row; otherwise ask Jurek to click.
- Do not stop for context. After a compaction re-read Progress.
- Last step: commit, push, release.

## 6. Proof

**Verification toolchain**

| Tool | Command | Binary |
|---|---|---|
| Unit tests | `./run-tests.sh` | Xcode `xcodebuild` (path set by the script) |
| Build without install | `./build-local.sh --no-install` | `swiftc`, 26.x SDK |
| Build and install | `./build-local.sh` | same, restarts `/Applications/StatusRing.app` |
| Browse check | `swiftc plans/reports/spike-instant-hotspot/browse.swift -o /tmp/hs-browse && /tmp/hs-browse` | `swiftc` |
| Network read-back | `ipconfig getsummary en0`, `ipconfig getifaddr en0` | system |
| Browse start and stop | `log stream --predicate 'process == "StatusRing" AND eventMessage CONTAINS "browsing"'` (Sharing logs "Started browsing" and "Stopped browsing"; confirm the filter in CP0) | `/usr/bin/log` |
| Screenshot | `screencapture -x out.png` | `/usr/sbin/screencapture` |
| Idle energy | `top -l 2 -s 30 -pid <pid> -stats pid,command,cpu,idlew,power` | `/usr/bin/top` |
| App standard | `cd ~/Projects/apps && python3 app-standard/check.py status-ring` (run from that folder) | `python3` |

No browser check, it is a native Mac app.

**Tests and the change that must turn each red** (make it, see it fail, undo it with the exact reverse edit)

| AC | Test | Red change |
|---|---|---|
| AC1 | Label table, bars and battery limits | Map 8 to "LTE" |
| AC2 | Controller: enable, join, idle; retry after one failed enable | Set enable attempts to 1 |
| AC3 | Sections: joined phone merged into one row, removed from nearby; decomposed and composed umlaut names match; two phones with one name stay two | Drop the filter on the nearby list |
| AC4 | Enable error, network not found, time limit: each ends in failure, late callback ignored, no `associate` after the limit | Remove the generation check; separately remove the cancel check before `associate` |
| AC5 | `stop()` during a join reaches the provider only after the join ended | Call the provider's stop at once |
| AC6 | Service with a factory that returns nil, and with an object lacking the selectors: reports `unavailable`, no devices | Return `available` for a nil session (do not remove the `responds(to:)` guard: that kills the whole test host instead of failing one test) |
| AC7 | `String(describing:)`, `String(reflecting:)` and `dump` of the credentials have no password | Remove `customMirror` |
| D10 | Hotspot join refused while the nearby controller is busy, rows disabled while a hotspot join runs | Remove the busy check |

**Live, in the installed app, with Jurek**
1. Phone hotspot off, Mac on another Wi-Fi: open the panel (AC1), compare with the macOS Wi-Fi menu, screenshot of both.
2. Click the row (AC2, AC3), read-backs and screenshot.
3. Phone in flight mode with Bluetooth off, click a row that is still listed, or wait until it is gone (AC4).
4. Close the panel three ways (back button, click outside, click on the glyph): "Stopped browsing" in the log each time, then the idle measurement (AC5). **This gates CP2**: nothing proves yet that `onDisappear` fires on every way to close the popover. If one is missing, also stop from the popover close path in `MenuBarController`.
5. `log show --last 10m --predicate 'process == "StatusRing"'` and `ps` during a join: check for the password without printing it (AC7).
6. Normal use still works: join a regular Wi-Fi, Wi-Fi off and on, Bluetooth panel, volume.

Before each commit read the changed files, never only an agent's report. A check that could not run is "unverified" and blocks done.

## Review (2026-12-13)

Independent review: ISSUES, no blocker, 13 findings (`plans/reports/plan-review-2026-12-13.md`). Worked in: 1 (D2, D5), 2 (checked in the spike, D7), 3 (D3, D4), 4 and 5 (D10), 6 (T0.2b), 7 (T1.1), 8 (CP1 shared types, builds, merge order), 9 (D3, D4), 10 (AC6 test), 11 (AC7), 12 (D11), 13 (live step 4). Declined: kill switch and version gate from 13 (D12).

## 7. Progress

**CP0, in progress (2026-12-13)**

- T0.1 PASS on unchanged code: `./run-tests.sh` 413 tests, 6 skipped, 0 failures; `./build-local.sh --no-install` built 2.3.1, signed with certificate; browse check lists the iPhone after 0.02 s; `screencapture`, `top` and `check.py` run (`check.py` notes only SHOULD: no tests/ dir).
- Log filter confirmed: the client process itself logs "Started browsing" and "Stopped browsing" (subsystem `com.apple.sharing`, category `Tethering`), so the filter from section 6 fits.
- T0.2b PASS: from the signed bundle, opened with `open`, the phone shows up after 0.09 s, callback off main, no Bluetooth or Local Network status needed by the script; only Location was asked (for the Wi-Fi name) and is allowed. Evidence: `plans/reports/spike-instant-hotspot/bundle-browse-output.txt`.
- T0.2 and T0.3 PASS (Jurek's go in the chat). Evidence: `plans/reports/spike-instant-hotspot/connect-output.txt`. Enable works without an entitlement, from a signed bundle.
  - Phone listed 0.46 s after start (no Wi-Fi at that moment). Attempt 1 failed after 6.9 s with `RPErrorDomain -71143`, attempt 2 succeeded after 7.1 s. Scan 1 found the network (4.3 s), `associate` 0.7 s, IP 1.2 s later. Start to joined: 20.6 s.
  - D2 final: block arguments are `(SFRemoteHotspotInfo, NSError)`, exactly one is non-nil, called off the main thread. `name`, `password`, `channel` exist.
  - D3 final: 5 scans with 2 s between them is enough (the first hit). D4 final: 2 enable attempts, needed in practice; 35 s and 25 s limits leave room (14 s and 6 s used).
  - D7 final: SSID equals `deviceName`, raw and normalised.
  - The hotspot survives `stopBrowsing` (checked 5 s later).
  - Surprise: after the Wi-Fi power cycle macOS rejoined the hotspot, not the earlier Wi-Fi. A power cycle does not bring the Mac back; Jurek picks the Wi-Fi by hand.

**CP0 PASS.**

**CP1, in progress**

- Changes to the plan: worktrees are made by hand (`git worktree add`), because the session does not run in this repo. Shared types (`InstantHotspotTypes.swift`): `start(onDevices:)` returns false when the API is missing (AC6); the cancel flag of D3 is the task cancellation of `join`; the password hiding of `HotspotCredentials` sits in the shared file, agent A tests it.
- T1.2 PASS (28 tests, `plans/reports/H-T1.2.md`), T1.1 PASS (30 tests, `plans/reports/H-T1.1.md`). Red changes from section 6 proven for AC1 to AC7, except that the second generation check (after the join phase) has no test that fails without it.
- Lead review: value limits of bars and battery now live only in the model. Merged on branch `instant-hotspot`, in the worktree `wt-service` of the session scratchpad.
- Check: full suite 471 tests, 6 skipped, 0 failures; `./build-local.sh --no-install` green. The real framework and CoreWLAN join run through the app code for the first time in the CP2 live check.

**CP1 PASS.**

**CP2, in progress**

- Trap: `build-local.sh` writes the current folder into the app as update source (`CSSourceDir`). The version that gets installed for good must be built in `~/Projects/apps/status-ring`, never in a worktree.
- T2.1 PASS (`plans/reports/H-T2.1.md`, rendered states in `plans/reports/cp5/`). Lead review: an old error line is now cleared when the panel opens again. Full suite 475 tests, 6 skipped, 0 failures; both builds green.
- Test build installed from the worktree for the live check. It must be replaced by the CP3 build from the real repo folder.
- Live so far, Mac already on the hotspot, operated through accessibility elements by name (no coordinates):
  - AC3 PASS: one row, checkmark, "5G, 2 of 4 bars, battery 50 percent", not listed under Nearby Networks (`cp5/live-joined-row.png`; full screenshots stay out of the repo, they show neighbours' network names).
  - AC5 partly: "Stopped browsing" after the back button and after a click on the glyph. Click outside: OPEN.
- OPEN, needs Jurek: AC1 and AC2 from another Wi-Fi, AC4 with the phone out of reach, AC5 click outside, AC7 log check during a join, normal use (regular Wi-Fi, Wi-Fi off and on).
- AC2 live, run 1 FAIL (18:21): hotspot on after 1.4 s, then "Hotspot network not found" after about 10 s. AC4 for "network never appears" PASS in the same run: error line shown, the earlier Wi-Fi was never left.
  - Cause, from the `airportd` log: macOS gives an app one live scan per 10 s ("requested a live scan less than 10 seconds after previous request, returning cached scan results"). The panel's own scan had used it; all 5 join scans (1.8 to 9.9 s later) got the cache from before the hotspot was on. A cached answer does not restart the 10 s. The CP0 spike had no scan before, so it did not see this.
  - D3 changed: up to 10 scans with 2 s between them (18 s of waiting), so at least one live scan always falls into the join. The 25 s limit of the join phase stays.
- AC5 click outside: Jurek closed the panel at 18:21:14, "Stopped browsing" in the log. All three ways PASS.
- Reading logs: use `/usr/bin/log`, in zsh `log` is a built-in command and returns nothing useful.
- Scan fix built: new test `testJoinOutlastsTheSystemScanThrottle`, red with 5 attempts, green with 10. Full suite 476 tests, 6 skipped, 0 failures.
- AC1 PASS from a regular Wi-Fi: phone listed at the first look after opening, 5G, bars, battery. (Comparison screenshot with the macOS menu not made.)
- AC2 and AC3 PASS, run 2 (18:24): 20 s from click to an IP in 172.20.10.x, no password prompt, IsExpensive TRUE, chain link in the glyph, one current row (`cp5/live-join-before-during-after.png`).
- AC7: 5641 log lines of the app during the join, none mentions a password; no child process, so no process argument. The log was searched for the word, not for the value itself (the value is not read on purpose).
- OPEN, needs Jurek: AC4 with the phone out of reach; normal use (regular Wi-Fi, Wi-Fi off and on, Bluetooth panel, volume).
- Last live round done by Jurek, answer "yes worked" to all five steps: join a regular Wi-Fi from the panel, Wi-Fi off and on, Bluetooth panel and volume, phone out of reach (AC4).

**CP2 PASS.** AC1 to AC8 done.

**CP3, in progress**

- Go for push to `main` and the public release 2.4.0: Jurek in the chat.
- Found by Jurek, not new in 2.4.0: secured networks ask for the password on every join from the panel. Known networks are readable (`CWInterface.configuration().networkProfiles`), but `associate` needs the password and reading the saved one makes macOS ask the user. Noted in README; a fix is a separate decision.
- Release v2.4.0 is public, tag and `main` at the same commit. `/Applications/StatusRing.app` is 2.4.0, built from the real repo folder. `check.py`: only the known SHOULD about a tests/ folder. Idle with the popover closed, 30 s: 0.1 % CPU, no power assertion.

**CP3 PASS. Plan done.** Open idea, not part of this plan: remember Wi-Fi passwords so known networks join without asking.
