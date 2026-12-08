# T0.7 CoreAudio dump (2026-12-08, macOS 27.2.1, 26B131)

Tool: `plans/reports/spike-coreaudio/dump.swift` (read-only). `privagg.swift` creates and destroys one private aggregate to test the MasterTapEngine case.

## Raw table

| ID | name | uid | transport | out | in | hidden | canBeDefault(out) | alive | class |
|---|---|---|---|---|---|---|---|---|---|
| 120 | J Dog Microphone | 9724A996-...-200200000003 | ccwd | 0 | 1 | 0 | 0 | 1 | adev |
| 61 | BlackHole 2ch | BlackHole2ch_UID | virt | 1 | 1 | 0 | 1 | 1 | adev |
| 113 | External Headphones | BuiltInHeadphoneOutputDevice | bltn | 1 | 0 | 0 | 1 | 1 | adev |
| 108 | MacBook Air Microphone | BuiltInMicrophoneDevice | bltn | 0 | 1 | 0 | 0 | 1 | adev |
| 101 | MacBook Air Speakers | BuiltInSpeakerDevice | bltn | 1 | 0 | 0 | 1 | 1 | adev |
| 128 | Jurek's AirPods Pro (input) | F8-D3-F0-97-89-41:input | blue | 0 | 1 | 0 | 0 | 1 | adev |
| 122 | Jurek's AirPods Pro (output) | F8-D3-F0-97-89-41:output | blue | 1 | 0 | 0 | 1 | 1 | adev |
| 57 | rekordbox Aggregate Device | com.Pioneer DJ.rekordbox Aggregate Device | grup | 1 | 0 | 0 | 1 | 1 | aagg |
| 60 | J&J | jk.both-headphones | grup | 0 | 0 | 0 | 0 | 1 | aagg |
| 53 | Multi-Output Device | ~:AMS2_StackedOutput:0 | grup | 1 | 0 | 0 | 1 | 1 | aagg |

## Per-device verdict (filter chain `selectableOutputDevices`, AudioOutputService.swift:284-293)

Chain: `isOutputDevice` (output stream count > 0) -> `!isHidden` -> `canBeDefaultOutput` -> `makeDeviceStatus` -> `isAlive` -> uid dedupe -> sort.

| Device | isOutput | !hidden | canBeDefault | alive | Result |
|---|---|---|---|---|---|
| J Dog Microphone | no | | | | dropped (isOutputDevice) |
| BlackHole 2ch | yes | yes | yes | yes | KEPT |
| External Headphones | yes | yes | yes | yes | KEPT |
| MacBook Air Microphone | no | | | | dropped (isOutputDevice) |
| MacBook Air Speakers | yes | yes | yes | yes | KEPT |
| AirPods Pro input (128) | no | | | | dropped (isOutputDevice), correct |
| AirPods Pro output (122) | yes | yes | yes | yes | KEPT |
| rekordbox Aggregate Device | yes | yes | yes | yes | KEPT |
| J&J | no (0 out streams) | | | | dropped (isOutputDevice), correct, not in the expected Sound-menu list |
| Multi-Output Device | yes | yes | yes | yes | KEPT |

## Finding

On this Mac, right now, the six expected Sound-menu outputs ALL pass the current filter chain. Nothing expected is dropped by any predicate. The plan's D6a assumption ("an aggregate is dropped by a predicate") is NOT reproduced by the source filter against live CoreAudio data. Candidate explanations to check in T1.2 (not tested here, would need the app or its logic run): (a) the installed `/Applications/StatusRing.app` (pid 97811) is an older build than the source; (b) the loss happens downstream of `availableOutputs` (UI in `MenuBar/StatusPopoverView.swift`, or a consumer that only lists `.bluetooth` and `.builtIn`), not in the filter; (c) the aggregate/virtual device was missing at the moment of the user's observation (rekordbox creates its aggregate on start, `grup` devices appear and vanish). Sort: rank builtIn 0, BT 1, usb 2, hdmi/dp 3, airplay 4, virtual 5, other 6; `grup` and `virt` both map to `.virtual` or `.other` (virt -> .virtual rank 5; `grup` falls to default -> `.other` rank 6). Neither is filtered.

Aside: the Sound menu shows `J&J`? It has 0 streams, so by definition no output. Fine.

## MasterTapEngine private aggregate (MasterTapEngine.swift:95-101)

Measured with `privagg.swift` (private aggregate with sub device BuiltInSpeakerDevice, created in-process, then destroyed):
- It IS listed in kAudioHardwarePropertyDevices (in the creating process).
- hidden = 0 (so `!isHidden` does NOT exclude it).
- canBeDefaultDevice(output scope) = 0, so `canBeDefaultOutput` excludes it. This is the property that distinguishes it today.
- `kAudioAggregateDevicePropertyComposition` returns the dictionary and contains `kAudioAggregateDeviceIsPrivateKey = 1` (aggregate-only, reliable discriminator).
- Caveat: the real engine adds a process tap and `TapAutoStart`; I did not run a tap (needs audio capture permission and would touch live audio). Whether canBeDefault stays 0 with a tap is unverified. Other processes may not see private aggregates at all.

## Proposed minimal filter change

Since nothing is dropped by the present chain, the minimal change is none for CoreAudio devices; keep the chain as is. To make "aggregates stay, MasterTapEngine's stays out" robust and independent of the canBeDefault accident, add one explicit predicate before `makeDeviceStatus`:

```swift
// Private aggregates (MasterTapEngine) never belong in the picker; user aggregates do.
.filter { !isPrivateAggregate($0) }   // class == 'aagg' and composition[IsPrivate] == 1, or uid prefix "com.jurek.statusring.master."
```

T1.2 fixture test: fake list with (rekordbox aggregate: out 1, canBeDefault 1, not private) must be kept; (private aggregate: canBeDefault 0 or isPrivate 1) must be dropped. Before changing anything, T1.2 should first reproduce the user's actual missing device in the running app (see explanations a to c).
