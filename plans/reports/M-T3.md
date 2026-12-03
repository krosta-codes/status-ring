PASS

# M-T3: Store wiring (AppAudioStore.swift only; no git commands, no helper added to AppAudioOwnership, no new unit tests)

## Changes
- State: `@Published private(set) master: String?`, `masterConnected: Bool`, `setMaster(_:)` (saveMaster posts the notification, clears masterFailed, reconciles). masterConnected refreshed on every reconcile (device-list listener already triggers it).
- Reload: `reloadSettingsIfChanged` reloads master and masterExclude before the unchanged-`appAudio` early return; `tick` debug poll also compares raw `appAudioMaster` and `appAudioMasterExclude`.
- `reconcile(debounceMaster:)`: passes master, bundleID, masterExclude to `owner`; then `reconcileMaster` (after applyEngine, so `appsWithEngine = engines.keys`). Target from `masterEngineTarget`. Exclusion from the raw process list (PID, own bundle, group bundle via `AppAudioService.responsiblePID` + NSRunningApplication) through `masterExclusion`, plus `ownProcessObject()`; own nil -> `master dropped no-own-object` (logged once, no engine, no failed mark).
- Life cycle: signature = target + sorted exclusion. Change -> new MasterTapEngine, start, `fadeIn()` + `old.fadeOut { stop }` in one turn. Start failure: old faded out, `masterFailed = signature`, log `master dropped start-failed <error>`, no retry until signature changes. Target nil -> fadeOut + stop.
- D12: only process-list triggered reconciles (service.onChange) under a running engine of the same target are debounced (one DispatchWorkItem, 300 ms, not re-armed while pending); all other triggers rebuild at once.
- D11 net: after a start the raw list is re-read; an own object missing from the exclusion triggers another reconcile (cap 3).
- D10 permission: `tickMaster` counts 3 s of zero input while a non-excluded app without own engine plays and permission is not granted -> `master dropped permission`, masterFailed, `permission = .suspectedDenied`. Input > 0 sets permission granted.
- tick/updateTickTimer count the master engine (didSet on masterEngine); debug line `master target=<uid> excluded=<n> own=<id> in= out=`, printed only while the engine exists (none with master Off). No timer for Off.
- rebuildAll, rebuildDevice, stop() handle the master engine; syncDeviceListeners adds master target (engine and saved master) to inUse.

## Proof
- `./run-tests.sh`: exit 0, 362 tests, 6 skipped, 0 failures.
- `./build-local.sh`: built, signed, installed 2.1.1; no warning from AppAudioStore (the one warning is VolumeStatusRow.swift:158, pre-existing). `pgrep -x StatusRing` = 87924 running.
- Smoke (afplay 440 Hz sine /private/tmp/sr-t3/sine.wav, BlackHole2ch_UID, 3 s volumedetect on "BlackHole 2ch"):
  - master ON: mean -53.1 dB, max -50.1 dB (signal; same level as the T2 live check)
  - master deleted + notification: mean -91.0 dB, max -91.0 dB (silence)
- Log lines (master on, 1 s cadence): `master target=BlackHole2ch_UID excluded=2 own=182 in=0.125 out=0.125` (excluded=2: own process object plus Status Ring's own helper entry; in = out at unity gain).
- Cleanup done: appAudioMaster deleted, appAudioDebug false, afplay killed (pgrep empty). Default output untouched.

## Not exercised live
Permission drop (D10), start-failure path, 300 ms debounce under a process burst, crossfade swap with a changed exclusion set (T2 covered the swap itself), per-app engine under master (AC5 ratio) and AC10 CPU, those are CP3/CP2 checks for the lead.

## Notes
- Ordering gap: a per-app engine created for an app is started before the master exclusion is rebuilt; under a process-list trigger the debounce widens that overlap to up to 300 ms, during which that app's audio could be captured by both taps (+6 dB) if it plays at once. Settings-triggered changes rebuild the master in the same main-thread turn, so the overlap is a few ms. If AC5 shows a burst, drop the debounce when the change adds an app-with-engine process.
- No MasterTapEngine bug found.

## Update after lead review (added-object rebuild)
`reconcileMaster`: debounce (300 ms) now applies only when the new exclusion set is a subset of the running engine's `excludedProcessObjects` (removals only). Any added object rebuilds at once with the crossfade. Rerun: `./run-tests.sh` exit 0, 362 tests, 0 failures, 6 skipped; `./build-local.sh` OK, StatusRing running (pid 89610). Smoke: master on mean -53.1 dB (log `master target=BlackHole2ch_UID excluded=2 own=182 in=0.125 out=0.125`), master deleted -91.0 dB. Cleanup: master key deleted, appAudioDebug false, afplay killed.

## D13 (output-capable devices, fault injection)
- AppAudioStore.swift: `outputDeviceExists(uid:)` (device exists and has output streams) is now the `deviceExists` for `owner` (per-app routes and master), `masterEngineTarget` and `masterConnected`. UI untouched (it lists `store.outputs`, outputs only). No pure helper and no new test (it needs real devices).
- MasterTapEngine.swift: top of `start()` throws `CAError("debug fault injection")` when `appAudioDebug` and `appAudioDebugFailMaster` are both true. Nothing else changed.
- `./run-tests.sh` exit 0, 363 tests, 0 failures, 6 skipped. `./build-local.sh` OK, app starts.
- Mute-proof source: `ffmpeg -re -stream_loop -1 -i sine.wav -f audiotoolbox -audio_device_index 1 -` (BlackHole is index 1 now), measured on BlackHole with avfoundation volumedetect.
- a) baseline -53.1 dB; master = BuiltInMicrophoneDevice + notification: -53.1 dB (source stays unmuted), no `master target=` line.
- b) master = BlackHole2ch_UID: -53.1 dB, `master target=BlackHole2ch_UID excluded=2 own=173 in=0.125 out=0.125` (the master replays the source, level same). Then appAudioDebugFailMaster=true, master deleted and set again: `master dropped start-failed debug fault injection failed (OSStatus 2003329396)` at 18:12:20, last engine line 18:12:17, source reads -53.1 dB on BlackHole 3 s later. Limit of the measure: the master target is BlackHole too, so the levels with the engine alive and after the drop are equal; the proof is the log (engine lines stop, start-failed) plus no stuck mute (-91 would show a muted source with no engine).
- Caveat, unexplained: in my first run (old app instance, same build) the source read -91 dB from step A on and later BlackHole captures hung until I quit and relaunched StatusRing; the rerun on the fresh instance gave the numbers above. I could not reproduce it. Possibly a wedged state from the earlier run (killed ffmpeg processes, rapid master toggling). Worth a second look at CP2 if a master ever leaves an app muted with no engine.
- Cleanup: appAudioMaster and appAudioDebugFailMaster deleted, appAudioDebug false, appAudio empty dict, ffmpeg and afplay killed (pgrep empty), notification posted. StatusRing was relaunched (pid 2412); default output untouched.
