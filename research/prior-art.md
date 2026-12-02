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
