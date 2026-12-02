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
