PASS

(All 9 steps ran. Notes: `head -c 0` is illegal on macOS, replaced by `> /dev/null`; debug-log lines only show the idle heartbeat, no per-app tap was active.)

## 1. run-tests.sh
`cd status-ring && ./run-tests.sh` exit 0
```
Executed 343 tests, with 6 tests skipped and 0 failures (0 unexpected) in 1.481 (1.555) seconds
exit 0 (full log: build/xctest.log)
```

## 2. build-local.sh
Script: swiftc build with CLT SDK, signs with local cert, kills running app, ditto to /Applications, `open`. Exit 0.
```
Built build/StatusRing.app (2.1.1, signed with certificate)
Installed /Applications/StatusRing.app
```
Only Swift warnings (e.g. VolumeStatusRow.swift:158 `var interaction` never mutated). `pgrep -x StatusRing` -> 62792 (running).

## 3. --list-audio-apps
Binary: /Applications/StatusRing.app/Contents/MacOS/StatusRing. Exit 0. Format `bundleID count 0`:
```
com.apple.finder 1 0
com.google.Chrome 3 0
net.whatsapp.WhatsApp 2 0
company.thebrowser.dia 3 0
com.apple.Terminal 1 0
com.jurek.statusring 1 0
```
(15 lines total)

## 4. defaults
- `defaults read com.jurek.statusring appAudio` -> exit 0, prints `{ }` (empty dict, key exists)
- `defaults read com.jurek.statusring appAudioMaster` -> exit 1, "Could not find key 'appAudioMaster' in domain" (as expected)
- `defaults export com.jurek.statusring - > /dev/null` -> exit 0

## 5. tascam-volume
- `DEVELOPER_DIR=... swift build` exit 0: "Build complete! (9.63 sec.)"
- `./build.sh` exit 0 (only builds release into tascam-volume/build/TascamVolume.app, no install, no restart): "Done: build/TascamVolume.app"

## 6. Debug log
`defaults write com.jurek.statusring appAudioDebug -bool true`, `log stream` 10 s with `afplay Submarine.aiff` at t+2s. 7 lines appeared (once per ~1 s heartbeat), none changed during afplay:
```
[com.jurek.statusring:appAudio] taps=0 handoff=inactive device=none tascamTapped=none
```
Lines do appear. No tap/handoff activity since no app has a per-app setting (appAudio is empty). appAudioDebug reset to false (read-back: 0).

## 7. BlackHole signal baseline
`timeout 20 /opt/homebrew/bin/ffmpeg -f avfoundation -i ":BlackHole 2ch" -t 3 -af volumedetect -f null -` exit 0, no permission prompt:
```
mean_volume: -91.0 dB
max_volume: -91.0 dB
```
Baseline is silence (below -80 dB), as expected.

## 8. CPU
`top -l 2 -stats pid,cpu -pid 62792`, second sample: `62792  0.0`

## 9. UI scan
`devibe_scan.py .../DuoBar/UI/AppVolumePanelView.swift --severity high` exit=0: findings 0, vibe score 0, "Clean, no tells detected".
