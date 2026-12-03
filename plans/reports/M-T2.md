PASS

# M-T2: MasterTapEngine

File: DuoBar/Services/MasterTapEngine.swift (new, only file touched; no git commands run).

## Share vs copy: copy
AppTapEngine is a per-app engine: it throws without process objects, its tap is `stereoMixdownOfProcesses`, its gain is a settable per-app value with a per-buffer ramp, and `render` and the shared pointer layout are private. Sharing would mean parameterizing the tap description, the gain model and the render ramp (per-sample for the crossfade), i.e. changing real-time code that AppAudioTests and AC2 to AC5 of the 2026-11-25 plan rely on. Copying leaves AppTapEngine byte-identical. Shared helpers still come from CoreAudioQuery.swift (CAQuery, CAError, check).

## Public API (`@available(macOS 14.2, *) final class MasterTapEngine`)
- `init(targetUID: String, excludedProcessObjects: [AudioObjectID])`, both `let`
- `start() throws`, `stop()`, `private(set) var isRunning`
- `fadeIn()`, `fadeOut(completion: @escaping () -> Void)` (completion on main after 15 ms + 10 ms margin; at once if not running; caller then calls stop())
- `var peaks: (input: Float, output: Float)` (reset on read)
- `static func ownProcessObject() -> AudioObjectID?` (TranslatePIDToProcessObject with getpid(), fallback scan of the process list by PID)
- `static let fadeSeconds = 0.015`

Behavior: global tap `stereoGlobalTapButExcludeProcesses`, mutedWhenTapped, private; aggregate "Status Ring master", target is main and clock, drift compensation, buffer 512, `setInterfaceInputs(on: false)`; stop() in AppTapEngine order. IO always runs (no pause). Gain starts at 0. Render: per-sample linear step toward target (step = 1/(0.015 * sample rate), rate read from the aggregate at start), state in a preallocated Float buffer (target, current, peaks, step), no allocation, lock, log or ObjC in render.

## Build and tests
- `./build-local.sh`: built, signed, installed; no warning from the new file.
- `./run-tests.sh`: exit 0, 362 tests, 6 skipped, 0 failures.

## Live check (throwaway, /private/tmp/sr-t2/main.swift + t2; compiles a copy of MasterTapEngine.swift and CoreAudioQuery.swift)
Source: looping afplay of a 440 Hz sine (default output untouched); engines to "BlackHole 2ch", own process object (183) excluded. volumedetect on BlackHole, 3 s each:
| step | mean / max dB |
|---|---|
| 0 no engine | -91 / -91 (silence) |
| 1 A started, gain 0 | -91 / -91 (silence; tap input peak 0.137, output peak 0.0) |
| 2 A after fadeIn | -53.6 / -49.3 (signal; output peak 0.136) |
| 2b A alone again | -53.1 / -50.1 |
| 3 A on, B started at gain 0 | -53.5 / -49.8 (no rise) |
| 4 swap (B.fadeIn + A.fadeOut, 4 s recording, swap at 2 s) | whole: -53.5 / -49.8; before swap max -50.1, after swap max -49.8 |
| 5 B alone after swap | -53.8 / -49.1; A stopped, B running |
| 6 B fadeOut + stop | -91 / -91 (silence) |
Swap peak over A alone: at most +0.3 dB vs the A-alone max (-50.1 / -49.3 across runs), far below the +1 dB limit (an unfaded overlap would be +5.7 dB). Absolute levels differ from the brief's -47 dB because ffmpeg's sine amplitude is 1/8 (-18 dB), not -15 dB; only ratios matter. afplay killed at the end (pgrep empty).

## Notes for T3
- Pass `ownProcessObject()` in the exclusion list at creation; if it is nil, do not start (or retry), because without it the tap loops its own output.
- Swap order: new engine `start()`, then `fadeIn()` on it and `fadeOut { old.stop() }` on the old one in the same main-thread turn.
- fadeOut's completion fires on a timer, not on rendered samples; if IO stalls it still fires, which is safe (stop() just ends a stalled engine).
