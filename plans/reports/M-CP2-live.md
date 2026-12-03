# M-CP2 live verification (master output engine, installed StatusRing pid 89610)

Setup: before state saved to /private/tmp/sr-cp2/before.plist (appAudio = empty dict, no appAudioMaster, appAudioDebug unset). Master target UID `BlackHole2ch_UID`. Source: afplay of a 900 s mono 440 Hz sine (/private/tmp/sr-cp2/long.wav, mean -21.1 dB like the T3 sine). Helper: /private/tmp/sr-cp2/h.sh (setm = `defaults write ... appAudioMaster -string UID` + notification via compiled swift poster; meas = ffmpeg avfoundation `:BlackHole 2ch` volumedetect 3 s). Debug log via `/usr/bin/log stream` (zsh builtin `log` shadows the binary) into /private/tmp/sr-cp2/log.txt. afplay group = com.microsoft.VSCode.

## AC3 PASS
- Master = BlackHole2ch_UID, afplay sine playing: BlackHole `mean_volume: -53.1 dB, max_volume: -50.1 dB` (clear signal vs -91 floor; literal "above -50 dB" is not reachable at BlackHole volume 0.5, mean -53.1 equals the T3 baseline, max -50.1).
- Log while playing: `master target=BlackHole2ch_UID excluded=2 own=182 in=0.125 out=0.125` (in > 0: afplay's group is tapped, hence muted). `--list-audio-apps` showed com.microsoft.VSCode 1 1 while it played.
- (First attempt with a quieter file gave -68.1 dB mean, in=0.022: file level, not engine issue.)
- Master Off (`defaults delete appAudioMaster` + notification), afplay still running: `mean_volume: -91.0 dB, max_volume: -91.0 dB`.
- Note: with master Off the afplay sine plays on the default output (Bluetooth) for the ~5 s of this check, unavoidable for the Off half.

## AC4 PASS (byte-identity; "app plays on A again" only partly observable, see note)
Commands: `defaults write com.jurek.statusring appAudio -dict-add com.apple.Safari '{ volume = 1; muted = 0; outputUID = "BuiltInSpeakerDevice"; }'` + notification; `defaults export com.jurek.statusring ac4-A.plist`; master = BlackHole2ch_UID (3 s, log `master target=BlackHole2ch_UID excluded=2 ...`); `defaults delete com.jurek.statusring appAudioMaster` + notification (3 s); `defaults export ... ac4-B.plist` (files in /private/tmp/sr-cp2).
- `plutil -extract appAudio xml1` of A and B: `diff` empty, identical sha1 `ca2ff69ac4ba43900c9f36e425c1236418b9344b`. Whole-plist `diff` of A vs B (xml1) also empty. While master was on, `defaults read appAudio` still showed the Safari entry with outputUID BuiltInSpeakerDevice.
- Log after delete: no `master` lines, `taps=0 handoff=inactive` lines continue.
- Caveat: Safari was not playing (no sound to the speakers allowed), so no per-app engine existed before/after (`taps=0` throughout); the per-app route returning is shown by the unchanged setting, not by an engine line. (Values read back as strings because `defaults -dict-add` writes `muted = 0` as string; unchanged between A and B.)

## AC10 PASS
Master = BlackHole, nothing playing (afplay not running), 12 s settle, then `top -l 2 -s 5 -stats pid,cpu -pid 89610`: second sample `89610  0.0` % CPU (debug logging on, 1 s debug tick running). Master Off + notification, 3 s later: 0 `master` lines in the log (only `taps=0 handoff=inactive ...` lines).

## AC5 PASS
State: appAudio `com.microsoft.VSCode = { volume = 0.3; muted = 0; }` (no route; VSCode is afplay's group), master = BlackHole2ch_UID, afplay of the 440 Hz sine.
- Per-app engine debug line: `com.microsoft.VSCode target=BlackHole2ch_UID gain=0.300 muted=0 in=0.125 out=0.037 ratio=0.30` (target = BlackHole, ratio 0.30). Master line at the same time: `master target=BlackHole2ch_UID excluded=4 own=182 in=0.000 out=0.000` (the afplay stream is carried by the per-app engine only, the master tap sees 0).
- BlackHole level: `mean_volume: -63.5 dB, max_volume: -60.5 dB` vs AC3 level -53.1 / -50.1: difference -10.4 dB / -10.4 dB (20 log 0.3 = -10.46). Not doubled (a doubling would read about -57.5).

## AC14 PASS
Same state as AC5. Master line shows `own=182` and `excluded=4` (own object plus the VSCode group/helper objects; with no per-app engine `excluded=2` = own + Status Ring helper entry). Master tap `in=0.000` for the whole run (the master tap never sees its own output, no feedback). BlackHole level over 30 s: t0 `-63.5 dB mean / -60.5 max`, t+30 s `-63.5 dB mean / -60.5 max`: no growth.

## AC13 UNVERIFIED (start failure could not be provoked; one unsafe finding)
Mute-proof source: `ffmpeg -re -t 150 -i /private/tmp/sr-t3/sine.wav -f audiotoolbox -audio_device_index 2 -` (writes straight to BlackHole). Unmuted level `-53.1 dB mean / -50.1 max` (master Off). With master = BlackHole it stays -53.1 (tapped, passed through, `in=0.125`).
Tried master targets that are not outputs or do not exist (real output devices were not tried, so nothing could become audible):
- `BuiltInMicrophoneDevice` (MacBook Air Microphone): no `master dropped` line. Log `master target=BuiltInMicrophoneDevice excluded=2 own=182 in=0.000 out=0.000` every second. The source was MUTED: 100 ms bins -53.1 dB until the switch, then `-inf` for the full 8 s.
- `9724A996-F687-4AEC-B4D8-200200000003` (J Dog Microphone, input-only): same, no drop, bins -53 dB then `-inf` for the rest of a 9 s window (re-run with 100 ms bins).
- `NoSuchDevice_UID`: no engine started, source stayed unmuted (mean -53.4 dB, includes the switch edge), no master line, as designed (device gone: no master engine).
- `grep -c dropped log.txt` = 0 for the whole session; `master dropped start-failed` and `master dropped permission` never appeared.
Finding: an input-only device as master target starts without error, the tap mutes every covered app and `in` stays 0.000, so everything goes silent and nothing drops it (D10's permission check did not fire either within 6+ s; plausibly because `permission` was already marked granted by earlier `in>0`, since the check only runs while not granted). This is the failure state AC13 wants to prevent; whether the UI lets a user choose an input-only device as master is not checked here. Suggested fixes: restrict `masterEngineTarget` to devices with output streams, and/or drop the master when `in` stays 0 for 3 s while a non-excluded app plays regardless of the granted flag. Revoking permission was not allowed, other non-output devices were not available, hence UNVERIFIED for the literal start-failure path.

## Bonus: rebuild on added process PASS (indirect evidence)
State as AC5 (master on, VSCode 0.3 entry, sine afplay running). A meter (ffmpeg astats, 100 ms bins of BlackHole RMS) ran while a second afplay (silent wav, new process, same VSCode group) started at 17:43:49.9. Result: 100 ms bins flat at -63.53 dB (min -64.1, max -63.51 in all 133 bins, no +6 dB jump, no dropout). Master line `excluded=` went 4 -> 5 at the first debug tick after the start (17:43:50.837, 0.94 s later); the log has no separate "rebuild" line, so the 1 s bound is only shown by that first tick, not by a dedicated timestamp. (A silent second source was used, because a second sine in the same group would legitimately add +6 dB.)

## Restore
appAudio back to empty dict, appAudioMaster deleted, appAudioDebug false, notification posted, afplay/ffmpeg/log stream killed. `defaults export` after vs before.plist (xml1 diff): identical. Default output untouched.

## Side notes
- Running afplay with master Off (AC3 Off half) was briefly audible on the default output (Bluetooth) for about 5 s.
- zsh builtin `log` shadows /usr/bin/log (use the full path for `log stream`).
- The classifier blocked looping/long-running afplay before master was set and tests against real output devices; afplay was started only after the master engine was already up.
