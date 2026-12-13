# Prior art: per-app output routing and master override

Researched 2026-12-02. Status: SoundSource done, open source section appended below as it is read.

## SoundSource (Rogue Amoeba, commercial, ideas only)

Sources: rogueamoeba.com/support/manuals/soundsource (print version), release notes 5.8 to 6.2, bundle inspection of /Applications/SoundSource.app (main executable is stripped from this install; SSAudio.framework strings and SSAudioPolicy.plist were readable).

- Row: level meter, volume with mute toggle, and an "output device selector next to an application or the system output". The manual does not describe the selector label. Expanding a row reveals effects. Compact view exists for less space.
- Model: "redirect audio from the default output". Release note: redirection applies only to audio headed for the system default output; an app with its own selector set to a non-default device is not redirected. Redirect default option is "Don't Redirect" / "No Redirect" (a quick config stores it). So the implicit state of every row is "follows System Default", an explicit pick is an override.
- System rows: "System Output Device" (all audio goes through it by default) and "System Sounds Output" (sound effects: either a secondary device or "match the system output").
- Master override: no "all apps to X" control found in manual or release notes. The equivalent is changing the System Output device itself (all non-overridden apps follow) plus Output Groups, which "work with both per-app audio and all of the Mac's audio at once" (6.0.0). Per-app picks always win over the system output; there is no force-all switch.
- Device gone: no documented per-app fallback. Documented pieces: "If a selected AirPlay device disappears, then reappears, its selection will now be restored" (6.0.5); "Device disconnections will no longer lead to SoundSource overriding the system's chosen default devices" (6.1.1); Preferred Device Order list picks the next system default when a device disappears (6.0). Bundle has a key SSAudioDeviceIgnoredOverrideKey and a "SSAudioTransientOverride" (not decoded, treat as unknown).
- Redirect switching: "instantaneous and smooth" since 6.1.0; changing system output avoids volume jumps. Multichannel is downmixed before effects.
- Call apps: SoundSource 6.2 added "leaving FaceTime and Phone call audio alone". Earlier (5.8.6, 5.8.8) capture of FaceTime, Messenger, WhatsApp, Phone audio was lost or failed; Zoom screen-share audio fixed in 6.0.6. In the bundle, com.apple.FaceTime, com.apple.mobilephone, callservicesd, avconferenced, net.whatsapp.WhatsApp are named in policy lists.
- Excluded: user "Excluded Applications" list, own section in the main window, drag from Applications to Excluded; VoiceOver excluded by default. Built-in ignore list in SSAudioPolicy.plist (system daemons: systemsoundserverd, callservicesd, avconferenced, replayd, audiomxd, loginwindow, mediaremoted, AirPlayXPCHelper, corespeechd, assistantd and more) and a neverCapture entry (Krisp). A "groups" list merges helper processes into one app row (Firefox, Teams, Music + AirPlayXPCHelper, Steam, Parallels, Roon, Bitwig).
- App list: favorites plus apps currently producing audio, plus apps that played in the last 60 seconds.
- Hog mode: devices in exclusive mode are special-cased (5.8.1 fix: audio no longer muted for processes sending to a hogged device).

## FineTune (ronitsingh10/FineTune)

License GPL-3.0 (copyleft, do not copy code; ideas only). Swift, CATapDescription based, active (pushed 2026-07). Cloned to /private/tmp/claude-501/prior-art/FineTune.

- Per-app output: yes, single device or multi-device ("Multi-device output"), plus device priority list with auto-fallback on disconnect.
- Row: app row has an icon-only DevicePicker trigger (Views/Components/DevicePicker.swift, TriggerStyle.iconOnly used in app rows). Popover lists "System Audio" first, then devices. Trigger text/icon logic: following default shows "System Audio"; explicit shows the device name and device icon; multi shows "N devices" or a hifispeaker.2 glyph; stale UID shows "Select". So the row shows the device as an icon, the name sits in the popover.
- Model: per-app state is `followsDefault` (Set of pids) versus explicit saved route (SettingsManager.isFollowingDefault / getDeviceRouting). New apps default to follow default. Changing the system default calls routeFollowsDefaultApps(to:), which switches only followers' taps.
- Master override: none. The "master" is the system default device itself (FineTune also owns a priority order that sets the default). System Sounds has its own picker with a "follows default" flag.
- Device gone (AudioEngine.swift ~line 1148 to 1170): saved device unavailable, app falls back to the current default "for now", the saved route is not persisted over, so it returns when the device reconnects. Same rule as Fader.
- Call apps: tests mention "BTCallMode" (Bluetooth headset call mode transitions), not app-specific call handling. Ignored apps: user can hide an app, "ignore" persists.
- Reuse: none (GPL). Ideas only.

## Background Music (kyleneideck/BackgroundMusic)

License GPL-2.0. Per-app volume only, via a virtual output driver (BGMDriver) that becomes the system default and forwards to the real device. No per-app output routing. Output device is a single global choice; TODO.md lists "revert to the previous output device when the output device is removed". Not relevant for routing, driver approach differs from taps. No reusable code (GPL; Apple sample code license also bundled).

## eqMac (bitgapp/eqMac)

License Apache-2.0. System-wide EQ, volume booster, balance, and a Pro "Volume Mixer" for per-app volume. No per-app output routing and no master override found in README or native tree. Output is a single global device. Nothing to reuse for routing.

## Other open source found by search

- Fader (pantafive/fader), MIT, macOS 15+, Swift 6, 94 stars, pushed 2026-11. The closest match: process tap + per-app volume + per-app output. Read in detail (clone at /private/tmp/claude-501/prior-art/fader):
  - Per-app route is pinned devices, shown as a device card inside the row: header line (app icon, name) plus one 48 pt row per pinned device with device name, an X to unpin, and its own volume slider (UI/AppRowView.swift routeCard, routeDeviceRow). An unrouted row is just name plus slider, meaning "plays on default output". Right-click menu item "Play on default output" clears the route (AppRowView.swift ~line 88).
  - Absent pinned device reads "Unavailable" with no slider, and the tap falls back to the default output so the app stays audible; the stored route survives and re-applies when the device returns (Audio/MixerEngine+Taps.swift lines 74 to 83).
  - A routed app's loudness lives on the per-device sliders; app-level gain and mute apply only when it follows default (MixerEngine+Taps.swift lines 12 to 19). Note this differs from the Status Ring requirement (per-app volume and mute stay with a master override), so keep the app slider active when routed.
  - Routing is done by dragging a device row onto an app row (drop zone highlight), not by a menu.
  - No master override either: the Output section is the system default output; dragging a device there adds it as a second simultaneous output.
  - Reusable (MIT, with notice): Audio/ProcessTap.swift, MixerEngine+Taps.swift, TapRebuildPolicy.swift, MultiOutputPolicy.swift, AudioDeviceMonitor.swift, DevicePriorityPolicy.swift, HALProperty.swift. Status Ring already has its own tap code, so use as a cross-check for rebuild-on-device-change logic rather than a copy.
- SonicFlow (altuzar/sonicflow), MIT, per-app volume with CATapMutedWhenTapped + private aggregate, no routing.
- Mimir (ThalesBMC/Mimir), no license, per-app volume only. AudioLane (winner14/audiolane), no license, per-app routing via BlackHole + ScreenCaptureKit, needs a virtual driver; skip.
- Searches found no open-source app with a "route all apps to X" master switch.

## Feature matrix

| Product | License | Per-app output | Row shows selection | Master / override | Device gone | Call apps |
|---|---|---|---|---|---|---|
| SoundSource 6 | Commercial | Yes (device or Output Group) | Selector next to row; default = follows System Output ("No Redirect") | No force-all. Changing System Output moves all non-overridden apps; Output Groups for all audio | AirPlay selection restored on return; defaults handled by Preferred Device Order; per-app fallback undocumented | 6.2: FaceTime and Phone audio left alone; call audio capture bugs 5.8.x; exclude list |
| FineTune | GPL-3.0 | Yes, single or multi | Icon-only picker in row; popover has "System Audio" + devices; name via device icon | None; only system default (it manages priority order) | Falls back to default, saved route kept for reconnect | No special handling found; BT call mode only |
| Fader | MIT | Yes, multi-device per app | Device card inside the row, name + slider per device; unrouted row = plain | None; Output section = system default | Shows "Unavailable", plays on default, route kept | Not addressed |
| Background Music | GPL-2.0 | No | n/a | Global output only | TODO item: revert to previous output | n/a |
| eqMac | Apache-2.0 | No (Pro per-app volume only) | n/a | Global output only | n/a | n/a |

## Recommendations for Status Ring

- Two-state model per app: "Follows default" (no stored route) versus "Pinned to device X". Store the pin as a device UID, not an AudioDeviceID. Both SoundSource and FineTune use this; it gives free "turn override off = restore" semantics.
- Row display: show the routed device as a visible chip next to the volume slider (device icon plus short name, truncated), not a generic speaker. Follower rows show "Default" or the current default device name in secondary color; pinned rows show the device name in primary color. SoundSource and FineTune hide the name behind a click; the user's complaint says show it.
- Selector menu: first item "System Default (device name)" then devices, checkmark on the active one, mirroring FineTune's "System Audio" first item. Add a "Play on default output" right-click shortcut as in Fader.
- Device gone: play on the system default so the app stays audible, keep the stored UID, show the chip as "Name (unavailable)" dimmed, re-apply automatically when the device returns (Fader and FineTune both do exactly this; SoundSource restores AirPlay on return).
- Master override as a top row "All apps": a single device picker plus on/off. Implement as an effective-route resolver: effective = master if on, else pin, else default. Do not overwrite per-app pins, so turning it off restores them. No product ships this; it is new ground, so label rows under an active master as "via All apps" (dimmed chip) so it is never a hidden state.
- Keep per-app volume and mute active while routed (Fader disables them when routed; do not copy that). Apply volume in the tap IOProc independent of the destination.
- Exclusions: copy SoundSource's policy. Do not tap system sound daemons or call services (systemsoundserverd, callservicesd, avconferenced, VoiceOver, loginwindow, mediaremoted, audiomxd, replayd, corespeechd) and merge helper processes into one app row (Firefox, Teams, Chrome helpers). For call apps (FaceTime, Phone, WhatsApp, Zoom, Teams) treat the master override as "skip unless the user routed that app explicitly" because SoundSource needed years of fixes and finally left FaceTime and Phone alone; Bluetooth headsets switch to a call profile and rerouting breaks them.
- System sounds are a separate row in SoundSource ("System Sounds Output", can match the system output). Decide explicitly whether the master override moves system sounds; the safe default is no.

## Control Center parity (2026-12-08)

Task T0.2 of `plans/2026-12-08-click-toggles-bluetooth-airpods.md`. Research only: no Bluetooth, AirPods, AirPlay or power code was run. Evidence comes from reading source on GitHub (cloned to a scratchpad) and from the local system (`ActionKit.framework` loctable). Statements marked "unverified here" must be confirmed by the CP0 spikes on this Mac (Darwin 27.2, build 26B131).

### Sources that matter most

| Project | License | Why it matters | Freshness |
|---|---|---|---|
| lingyired/status-trio (github.com/lingyired/status-trio) | Apache-2.0 (its `Sources/AirPodsAudioContext/` is MIT) | Sibling of Status Ring (DuoBar-like combined status icon). Ships AirPods listening mode, Conversation Awareness, Bluetooth power, Low Power Mode, connect/disconnect on macOS 26/27 | pushed 2026-12-08 |
| dendotai/io (github.com/dendotai/io, `docs/airplay.md`, `docs/sound-menu.md`, `io/Audio/AirPodsListeningMode.swift`) | MIT | Sound menu clone measured on macOS 27.0.1 and 27.2.1; documents what fails for AirPlay on exactly this OS | pushed 2026-12-07 |
| insidegui/NoiseBuddy (github.com/insidegui/NoiseBuddy) | BSD-2-Clause | Original private-API prior art for listening mode (AVOutputDevice and IOBluetoothDevice paths) | last push 2024-05-28, issues disabled; not proven on macOS 27 by itself |
| toy/blueutil (github.com/toy/blueutil) | MIT text in `LICENSE.txt` (GitHub shows NOASSERTION) | Bluetooth power and connect/disconnect reference | v2.14.0, 2026-09-09 |
| odlp/bluesnooze | MIT | Minimal bridging header for `IOBluetoothPreferenceSetControllerPowerState(int)` | 2024-02-19 |
| LibrePods | GPL-3 | Not read; AAP protocol facts used below come from status-trio's MIT/Apache code comments and constants only, no code copied | n/a |

### Feature matrix

| Feature | Mechanism | Works on recent macOS? Evidence | Change events? | License of reusable code | Recommendation |
|---|---|---|---|---|---|
| AirPods listening mode, read and set (Off, Transparency, Adaptive, Noise Cancellation) | A: CoreAudio HAL property `lstm` (selector `0x6C73746D`, UInt32, global scope, main element) on the AirPods audio device, support mask `lsms` (`0x6C736D73`, bit0 ANC, bit1 Transparency, bit2 Adaptive; Off has no bit). Values 1 Off, 2 ANC, 3 Transparency, 4 Adaptive. B: private `IOBluetoothDevice classicPeer` then KVC `listeningMode` (UInt8, same values 1..4), plus `isANCSupported`, needs a live `CBClassicManager` | A: status-trio `Sources/StatusTrioCore/Audio/BluetoothListeningModeHAL.swift`, `BluetoothListeningModeController.swift` (appcast mentions AirPods 5 and fixes through 2026-12). B: dendotai/io `io/Audio/AirPodsListeningMode.swift` "tested on macOS 27.0.1", io `docs/sound-menu.md` shows the four modes for AirPods Pro and three for Max on 27.2.1 | A: yes, `AudioObjectAddPropertyListenerBlock` on `lstm` per device (status-trio `syncSubscriptions`/`subscribe`, section "External lstm changes"). B: no, read on open only | A: Apache-2.0 (status-trio, reimplement from the 3 selectors, attribute in NOTICE if code is copied). B: MIT (io). NoiseBuddy BSD-2 | Use A as primary: no ObjC private classes, no entitlement, has change events so the checkmark follows the Sound menu. Gate at runtime (`lstm` exists, 4 bytes, settable; `lsms` readable) and fail closed. Write, then confirm by reading `lstm` back (status-trio polls briefly for settle). B as fallback only. Spike: read `lstm`/`lsms` (read-only first), then one set, then register the listener |
| Conversation Awareness read and set | A: `AVOutputDevice` selectors `supportsConversationDetection`, `isConversationDetectionEnabled`, `setConversationDetectionEnabled:error:`, reached via `+[AVOutputContext sharedSystemAudioContext]` then `outputDevice`, which needs the in-process `SecTaskCopyValueForEntitlement` interpose for `com.apple.avfoundation.allow-system-wide-context`. B: AACP over L2CAP PSM `0x1001` (`IOBluetoothDevice openL2CAPChannelAsync:withPSM:delegate:`), conversation value at key `0x28` (1 = on, 2 = off), adaptive strength key `0x2e` | A: status-trio `Sources/StatusTrioAirPodsHelper/main.m` + `Sources/AirPodsAudioContext/context.c`: short-lived helper, re-exec with `DYLD_INSERT_LIBRARIES`, entitlement `com.apple.security.cs.allow-dyld-environment-variables` (`Support/AirPodsHelper.entitlements`). io `docs/airplay.md`: without the interpose, `sharedSystemAudioContext` returns nil (error -12029) on 27.2.1, and ad hoc signing the real restricted entitlements gets the process killed by AMFI. B: status-trio `AirPodsSystemControls.swift`; its own comment warns that opening a second AACP channel while streaming can make AirPods drop and bounce audio to the speakers and wedge `bluetoothd` (their issue #323) | A: no (poll or read on panel open). B: yes, the channel pushes packets, but it is the risky path | status-trio helper (Apache-2.0), `context.c` MIT (c) 2026 Raul. NoiseBuddy's fishhook variant (BSD-2) is the older form; status-trio notes in-binary interpose does not work, only an inserted dylib does | Hard one. Two clean options: (1) status-trio helper pattern (separate small signed helper, one-shot `read` / `ca-on` / `ca-off`, verifies route and device ID, 4 s alarm). Cost: DYLD_INSERT needs hardened runtime exception on the helper only. (2) Hide Conversation Awareness when the helper is absent. Do not open AACP channels while audio plays. Read on panel open, no timer (D9). Spike on this Mac: run the helper once with `read` only, then toggle once |
| AirPlay targets, list and select inline | A: private `AVOutputDeviceDiscoverySession` / `AVOutputContext`. B: Accessibility press on the Sound menu (`com.apple.menuextra.sound`, row `AXCheckBox` id `sound-device-<name>`). C: public `AVRoutePickerView`. D: Bonjour `_airplay._tcp` for names only | A: fails on 27.2.1. dendotai/io `docs/airplay.md`: discovery session returns 0 devices (`audiomxd`: no available routes), `sharedSystemAudioContext` nil, MediaRemote `ClientNotEntitled`; Control Center's entitlements (`allow-system-wide-context`, `allows-access-to-device-list`, `allows-set-output-device`, `mediaremote.send-commands`) are restricted. C: routes only the sound of the app that holds the view, not the system output. B: two clean runs on 27.2.1, needs Accessibility, menu must be open about 1 s, ids undocumented. CoreAudio lists an AirPlay device (transport `airp`, name "AirPlay") only after a pick (docs/airplay.md; status-trio `docs/known-limitations.md` "Apple TV and HomePod have no trustworthy Bluetooth identity") | n/a | io is MIT; Robschke/clamshell `ControlCenterSound.swift` is MIT (github.com/Robschke/clamshell, not read in full) | Plan D6b: option (1) is unlikely. Do not build on `AVOutputDeviceDiscoverySession`. Do not use `AVRoutePickerView` as a system output switch (wrong scope). Recommended: show CoreAudio devices; add an "AirPlay…" row that performs the B route (open Sound menu through AX, or fall back to opening Sound settings) when Accessibility is granted; no inline list of idle AirPlay receivers. A spike may try the status-trio interpose dylib against `AVOutputDeviceDiscoverySession` (io lists it as not tested), time-boxed. Dedupe a selected AirPlay target against the CoreAudio `airp` device (R11) |
| Bluetooth controller power on/off | `IOBluetoothPreferenceGetControllerPowerState() -> Int32`, `IOBluetoothPreferenceSetControllerPowerState(Int32)` in `IOBluetooth.framework`, resolved with `dlopen`/`dlsym` (status-trio `Monitoring/IOBluetoothRadioPowerBackend.swift` resolves at runtime so a removed symbol degrades to opening Settings) | Probably yes: status-trio ships it on 27 (appcast: "Bluetooth switch", "Improved Bluetooth permission handling, the power helper"). blueutil v2.14.0 is current (2026-09). blueutil issue #100 (macOS 15.3/15.4, M1/M2) reports `--power 0` flips the switch UI but a Bluetooth mouse keeps working, later explained by that user having a dongle mouse; issue #78 (Ventura) "Failed to switch bluetooth power on in 10 seconds" after sleep is an OS state problem (Settings toggle also failed). Not verified here on 27.2 | The state change is already observed (`BluetoothService.swift:14-24`) | blueutil MIT; bluesnooze MIT bridging header; status-trio Apache-2.0 | Use `dlsym` resolution (not `@_silgen_name`) so a missing symbol falls back to opening Bluetooth Settings. Read back the state after set; allow up to about 10 s (blueutil does) via the existing notification, no polling timer. Fallback that needs no private symbol: Shortcuts action "Set Bluetooth" (`is.workflow.actions.bluetooth.set`, per pfgithub/scpl docs; loctable string `${operation} Bluetooth ${state}` present locally) |
| Connect and disconnect paired devices | `IOBluetoothDevice.pairedDevices()`, `openConnection()`, `closeConnection()` (public IOBluetooth) | blueutil `--connect/--disconnect` is the same API. Issues #92 (Sonoma "General failure"), #87, #82, #79 show device-specific failures (devices not listed or reported connected wrongly), not a general break | Yes: `IOBluetoothDevice.register(forConnectNotifications:selector:)` and per-device `register(forDisconnectNotification:selector:)` | blueutil MIT | Use as planned (D4), on a background queue. Requires the Bluetooth TCC grant and `NSBluetoothAlwaysUsageDescription` in Info.plist: blueutil issues #94, #95 show `abort` (SIGABRT) without it; status-trio notes `pairedDevices()` starts a CoreBluetooth TCC check that aborts a process lacking the key (also in unit-test hosts, guard it behind a seam) |
| Low Power Mode toggle via Shortcuts | Shortcuts action "Set Low Power Mode", `is.workflow.actions.lowpowermode.set`, run with `/usr/bin/shortcuts run` | Toggle exists. Local file `/System/Library/PrivateFrameworks/ActionKit.framework/Resources/Actions.loctable` (en_GB) has `${operation} Low Power Mode ${state}` and `${operation} Low Power Mode` and the shared option string "Toggle"; a2/swift-shortcuts `SetLowPowerMode.swift` lists `turnOn`, `turnOff`, `toggle`. Mac availability of this action and the runtime result are unverified here (T0.5 spike: create the Shortcut and run it once) | Yes: `NSProcessInfoPowerStateDidChange` (already observed, R6) | n/a | D2 holds: one Shortcut with Toggle is enough, fall back to two Shortcuts only if the spike shows no Toggle in the Mac editor. Alternative seen in status-trio: a privileged `pmset` helper daemon (`Sources/StatusTrioPowerHelper/`), rejected by decision (no root helper) |

### Selectors and symbols for the spikes (exact strings)

- CoreAudio HAL (public API, private property selectors), on the AirPods output `AudioDeviceID`, address `{selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain}`: `lstm` = `0x6C73746D` (get, set, UInt32), `lsms` = `0x6C736D73` (get), `iaap` = `0x69616170` (marker, optional). Listener: `AudioObjectAddPropertyListenerBlock(deviceID, &lstmAddress, queue, block)`.
- IOBluetooth private: `-[IOBluetoothDevice classicPeer]`, `-[IOBluetoothDevice isANCSupported]`, on the peer `listeningMode` (UInt8) / `setListeningMode:`, `productID`; init the manager with `+[CBClassicManager alloc]` `initWithQueue:options:` (selector `initWithQueue:options:`) and keep it alive.
- AVFoundation private (NoiseBuddy `AVFoundation-Private.h`): `+[AVOutputContext sharedSystemAudioContext]`, `-[AVOutputContext outputDevices]`, `-[AVOutputContext outputDevice]`, `-[AVOutputContext associatedAudioDeviceID]`, `-[AVOutputDevice deviceID]`, `currentBluetoothListeningMode`, `availableBluetoothListeningModes`, `-setCurrentBluetoothListeningMode:error:`, and (status-trio) `supportsConversationDetection`, `isConversationDetectionEnabled`, `setConversationDetectionEnabled:error:`. Mode strings: `AVOutputDeviceBluetoothListeningModeNormal`, `AVOutputDeviceBluetoothListeningModeActiveNoiseCancellation`, `AVOutputDeviceBluetoothListeningModeAudioTransparency` (no Adaptive constant in NoiseBuddy, so this path predates Adaptive). Entitlement checked in-process: `com.apple.avfoundation.allow-system-wide-context` through `SecTaskCopyValueForEntitlement`.
- Power: `IOBluetoothPreferenceGetControllerPowerState`, `IOBluetoothPreferenceSetControllerPowerState`, optional availability probe in status-trio's backend.
- Shortcuts: `is.workflow.actions.lowpowermode.set` (parameter `operation`: turn on, turn off, toggle), `is.workflow.actions.bluetooth.set`.

### Open risks to check in the spikes

1. `lstm` write on 27.2 with AirPods currently streaming: confirm it does not bounce audio; read back after write.
2. Conversation Awareness helper: needs `DYLD_INSERT_LIBRARIES`, which a notarized hardened-runtime build allows only with the `allow-dyld-environment-variables` entitlement on the helper. Decide if Jurek accepts that for a helper that forges one entitlement answer for itself only (status-trio's comment: it forges only that one key). If not, ship listening mode without Conversation Awareness.
3. AirPlay: expect "no inline listing". Record in D6b and the README.
4. Per-device listener lifetime (D9): subscribe only while the output panel is open.

## Instant Hotspot (2026-12-13)

For `plans/2026-12-13-instant-hotspot.md`. Sources: a local read-only spike on macOS 27.2.1 (`plans/reports/spike-instant-hotspot/`), strings of Apple's own binaries, source read on GitHub (nothing from there was run). REA was not used: `Sharing.framework` exists only inside the dyld shared cache, and runtime introspection plus the read sources answered the questions.

### How Apple does it

- Discovery: `SFRemoteHotspotSession` in the private `Sharing.framework` talks XPC to `sharingd`. `Wi-Fi.appex` (System Settings) uses the same class ("Start instant hotspot browsing", "Associating to instant hotspot: %@").
- Connect, from the log strings in `airportd`: enable the phone's hotspot, scan for the returned network, retry after a delay when it is not visible yet ("Failed to scan for hotspot network, ... %i attempts left, retrying in %dms"), then associate.
- `airportd` has its own hotspot calls (`__browseForHotspots...`, `__connectToHotspot`). omacchiato's source comment says these need Apple entitlements; not tested here. `sharingd` answers without one (tested here: browsing).
- Network type labels: exported C function `SFHotspotNetworkTypeString(UInt8)`. Output on 27.2.1: 0 None, 1 1x, 2 GPRS, 3 EDGE, 4 3G, 5 HSDPA, 6 4G, 7 LTE, 8 5G, 9 and up Unknown.
- The furiousMAC protocol notes list signal bars as 0 to 4 (their own example shows 5, so clamp).

### Projects

| Project | License | Browse | Connect | Worth taking |
|---|---|---|---|---|
| fanglinwei/Combo `Combo/Network/HotspotControl.swift` | MIT | yes | not in this file | Strict value parsing, injectable session factory, ignores callbacks of an old session |
| bestutsengineer/caffeine `Sources/HotspotWorker.swift` | MIT | yes | `enableRemoteHotspotForDevice:`, then CoreWLAN scan and associate | Swift block passed through `perform`, scan retry, associate without a subprocess |
| EEvan00/Glance `Sources/HotspotBridge/HotspotBridge.m` | Apache-2.0 | yes | `enableRemoteHotspotForDevice:`, then CoreWLAN, up to 4 attempts | Generation counter that cancels a stale join |
| TheOriUHD/Tether `Sources/HotspotBridge.m` | MIT | yes | `enableHotspotForDevice:` | Nothing extra (subclasses the private class) |
| wicksipedia/omacchiato `helper/bar/Network.swift` | MIT | yes | `enableHotspotForDevice:`, then `networksetup` | Avoid: the hotspot password is a process argument, visible in `ps` |
| samihalawa/mac-auto-hotspot `Sources/main.m` | MIT | yes | same, up to 3 enable attempts | Its note that the Bluetooth link to the phone often fails on the first try. Avoid: password as process argument, 5 s timer |
| jackson-storm/DynamicNotch | GPL-3.0 | yes | no | Ideas only, no code (Status Ring is MIT) |

### The two connect calls

Read from a decompiled iOS 18.2 `Sharing.framework`; the method signatures on macOS 27.2.1 match, the block arguments still need the live check in CP0.

- `enableRemoteHotspotForDevice:withCompletionHandler:` calls back `(SFRemoteHotspotInfo?, NSError?)`; info has `name`, `password`, `channel`. Without an XPC connection it calls back with an error. **Use this one.**
- `enableHotspotForDevice:withCompletionHandler:` calls back `(name, password, error)` and never calls back when there is no XPC connection.
- Both need a session that is browsing: `startBrowsing` creates the XPC connection, so `stopBrowsing` must wait until a running enable has answered.
