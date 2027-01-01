<p align="center"><img src="docs/menubar.png" width="112" alt="Status Ring in the menu bar"></p>

# Status Ring

Class: public · Mac · AI: no · rung 2

**Battery, network and volume in one tiny menu bar glyph, because your menu bar is not a parking lot.**

[![License](https://img.shields.io/badge/license-MIT-black)](LICENSE) ![Platform](https://img.shields.io/badge/macOS-13%2B-black) [![Release](https://img.shields.io/github/v/release/krosta-codes/status-ring)](https://github.com/krosta-codes/status-ring/releases)

## Why this exists

My menu bar had a battery icon, a Wi-Fi icon, a volume icon and a system monitor, all fighting the notch for space. [DuoBar](https://github.com/Mikeli7666/DuoBar) by Mike Li had the right idea: pack the essentials into one glyph. Status Ring is my fork of it, tuned to how I read it at a glance, with CPU and memory folded in so I could delete my separate system monitor app.

## What it does

- **Ring:** battery level. Charging adds a bolt and turns green; full on the adapter is a closed green ring.
- **Center:** Wi-Fi, Ethernet, Personal Hotspot (the chain link, as in Control Center) or offline.
- **Four dots:** output volume.
- **Desktop Macs** (no battery) get the Adaptive Ring, which shows system load instead.
- **Click it** for a popover: battery details, network speed, nearby Wi-Fi, audio output and input switching, volume and brightness, CPU, memory and storage tiles. Cards can be reordered.
- **App Volume:** per-app volume (0 to 100 %, no boost), mute and per-app output device, remembered per bundle ID. Open it from the chevron on the Volume card. Needs macOS 14.2 or later.
- **All apps (master output):** the first row of App Volume sends every app, calls included, to one device in one click. Each row then shows that device in grey, and its own menu is locked ("Set by All apps"). Volume and mute per app still apply. Set it back to Off and every app returns to the output you gave it before; those routes are never changed. Each row always shows its output as text ("MacBook Air Speakers", "Default", or a name with "(not connected)").
- **Round icons are switches,** like Control Center: tap the Network icon for Wi-Fi on/off, the Bluetooth icon for Bluetooth on/off, the Battery icon for Low Power Mode. Tap the rest of the row for its details.
- **Personal Hotspot:** joined over Wi-Fi it gets its own section with the chain-link icon at the top of the Wi-Fi panel, like the macOS Wi-Fi menu. Detected from the network macOS marks as expensive; USB and Bluetooth tethering show the chain link too.
- **Instant Hotspot:** your iPhone (same Apple Account, Bluetooth on) is listed in the Wi-Fi panel even while its hotspot is off, with signal, network type and battery. One click turns the hotspot on and joins it, no password. Takes about 20 seconds.
- **Bluetooth card:** connected devices at a glance; tap it for all paired devices, tap one to connect or disconnect.
- **Audio output** lists every device the macOS Sound menu lists, aggregates and virtual devices included. With AirPods as output it shows **Listening Mode** (Off, Transparency, Adaptive, Noise Cancellation; only the modes your AirPods support), and the checkmark follows changes made in the macOS Sound menu. **AirPlay…** opens the macOS Sound menu, where AirPlay speakers and TVs live (see Known quirks).
- While the popover is open, the volume keys move its slider instead of popping the system overlay (needs Accessibility).

## Install

| You need | Why |
|---|---|
| macOS 13 or newer | SwiftUI APIs the app uses |
| Xcode Command Line Tools | builds the app; no full Xcode needed |

1. Clone and run the installer:

   ```
   git clone https://github.com/krosta-codes/status-ring.git ~/Projects/apps/status-ring
   ~/Projects/apps/status-ring/install.sh
   ```

   It checks your Mac, builds with `swiftc`, installs to `/Applications` and starts the app.

2. Popover › Settings › **Launch Status Ring at login**.

3. Optional, saves re-granting Location and Bluetooth after every update: an "Apple Development" certificate from Xcode is used if you have one (it also lets Status Ring remember Wi-Fi passwords). Otherwise create a local signing certificate once. Keychain Access › Certificate Assistant › Create a Certificate…, name `<Your name> Local Signing`, Identity Type "Self-Signed Root", Certificate Type "Code Signing". Run `install.sh` again.

4. Optional, for the Low Power Mode switch on the Battery icon: allow exactly the two `pmset` commands without a password (you type your password once):

   ```
   echo "$(whoami) ALL=(root) NOPASSWD: /usr/bin/pmset -a lowpowermode 0, /usr/bin/pmset -a lowpowermode 1" | sudo tee /etc/sudoers.d/statusring-lowpower >/dev/null && sudo chmod 440 /etc/sudoers.d/statusring-lowpower && sudo visudo -c
   ```

   Without it a tap on the Battery icon shows "Set up the Low Power toggle: see README". Undo: `sudo rm /etc/sudoers.d/statusring-lowpower`.

5. Optional, for **AirPlay…**: System Settings › Menu Bar › Sound › Always show. The AirPlay entry then opens the real Sound menu; without it, it opens Sound Settings › Output, which does not list AirPlay devices.

Permissions it may ask for: **Location** (macOS only reveals the Wi-Fi network name to apps with it), **Bluetooth** (recognises Bluetooth audio devices, switches Bluetooth and connects paired devices), **Accessibility** (volume keys and opening the Sound menu for AirPlay, optional), **System Audio Recording** (per-app volume, optional; asked on the first per-app change, lives in Privacy & Security › Screen & System Audio Recording).

## Updates

Status Ring checks this repo's releases 30 s after start and once a day. A new version puts **Update to vX.Y.Z** in the popover footer; it pulls your clone, rebuilds and restarts. Settings › General has **Check now** and the daily-check toggle.

The check is one request to the GitHub API and nothing else. Turn it off in Settings, or `defaults write com.jurek.statusring updateCheck -bool false`.

## Build by hand

```
./build-local.sh               # build, install to /Applications, restart
./build-local.sh --no-install  # build only, into build.noindex/StatusRing.app
```

The macOS 27 SDK needs Xcode's SwiftUI macros, so the script picks the newest 26.x (or older) SDK from the Command Line Tools. Override with `SDK=/path/to/MacOSX.sdk`. Version lives in `VERSION`.

## Tests

```
./run-tests.sh                 # whole XCTest suite
./run-tests.sh AppAudioTests   # one test class
```

Needs Xcode in `/Applications` (the build itself does not). The script sets `DEVELOPER_DIR`, so `xcode-select` can stay on the Command Line Tools.

## Privacy

| What | Where it goes |
|---|---|
| Battery, network, audio, system stats | read locally, never sent anywhere |
| Wi-Fi name (Location permission) | used for display only |
| Wi-Fi password, typed or approved from macOS | your login keychain, only after the join worked; never logged |
| App audio | processed live on this Mac, never recorded or sent |
| Update check | one request to api.github.com, no data about you |

## What it reports

- A value that cannot be read shows "n/a", never 0. A failed switch, connection or update says so; a Bluetooth request without an answer is named as that.
- App Volume: a volume or output that is not in effect is marked "Not applied". "Reset" offers Undo while the panel is open.
- Wi-Fi, Bluetooth, Low Power Mode, output and volume are direct switches as in Control Center: they act at once and the same control reverses them.
- Motion is off under Reduce Motion and in Low Power Mode.
- A Personal Hotspot join takes about 20 seconds, shows a spinner and has no Stop button.
- "Sound Settings…" and the other Settings entries keep the ellipsis of the macOS menus, although they only open a window.
- The Dock icon is an option you switch on (Settings › General), so it stays while no window is open.

## Known quirks

- Without Location permission the Wi-Fi name shows as hidden. That's macOS, not us. Promise.
- The source folders are still called `DuoBar`. Renaming 100 files buys nothing and makes merging upstream fixes harder.
- Built without Xcode, so the asset catalog is precompiled in `assets/`. Change the icon there, not in `Assets.xcassets`.
- App Volume needs macOS 14.2 or later. On older systems the section is simply not shown.
- With TascamVolume running and the TASCAM US-4x4 as default output, TascamVolume applies the per-app levels (handoff). An app routed explicitly to the US-4x4 is also scaled by TascamVolume's master keys.
- Builds without the local signing certificate (other users' updates) ask for the System Audio Recording permission again after each update.
- Per-app settings live in the `appAudio` defaults key, a dictionary keyed by bundle ID: `{ volume = 0.3; muted = 0; outputUID = "<device UID>"; }`. `outputUID` is optional (absent means follow the default output); an entry at 100 %, unmuted, without `outputUID` is removed.
- All apps is stored as `appAudioMaster` (a device UID; absent means Off). If that device is unplugged, All apps acts as Off until it returns; the menu shows it with "(not connected)". Only devices with outputs count.
- DJ and DAW apps stay outside All apps and keep their own output: `appAudioMasterExclude` is a list of bundle ID prefixes, default `com.native-instruments.`, `com.ableton.live`, `com.pioneerdj.`. Change it with `defaults write com.jurek.statusring appAudioMasterExclude -array <prefix> ...`.
- System sounds (alerts, notifications) follow All apps too.
- Energy: while All apps is on, Status Ring keeps one audio stream to that device running, also in silence (measured under 1 % CPU idle). Stopping it would let every app play on its old device again, because a paused tap releases the apps it mutes. With Bluetooth headphones as the target they stay awake while All apps is on. The off switch is All apps = Off; with Off nothing extra runs.
- Calls: echo cancellation in call apps works against the device the app itself chose. If the other person hears an echo while All apps points at a speaker, use headphones or set All apps to Off for the call.
- Private APIs: Bluetooth on/off uses `IOBluetoothPreferenceSetControllerPowerState` (the call blueutil uses), Listening Mode uses the AirPods' CoreAudio properties `lstm`/`lsms`. A future macOS can break either; the switch then reports that it is unavailable instead of crashing.
- Instant Hotspot uses `SFRemoteHotspotSession` from Apple's private `Sharing.framework`. If a future macOS drops it, the phone rows stay away and the rest of the Wi-Fi panel works as before. The hotspot password is used once for the join, never logged or stored by Status Ring.
- Joining a hotspot can take 10 seconds longer than you expect: macOS allows an app one real Wi-Fi scan per 10 seconds, and opening the panel uses one.
- Wi-Fi passwords: macOS hands out a saved one only after you approve it with an administrator's name and password. Status Ring asks for that on the first click on a network macOS knows; decline and you can type the Wi-Fi password instead (asked once per network until the app restarts). After a successful join it keeps the password in its own login keychain entry (`com.jurek.statusring.wifi`). Delete entries in Keychain Access. This needs a build signed with an "Apple Development" certificate (free, Xcode › Settings › Accounts › Manage Certificates); with other certificates macOS locks the entry to one exact build, so those builds save nothing and ask on every join.
- Conversation Awareness is not offered: macOS only lets entitled Apple apps change it. It stays in the macOS Sound menu.
- AirPlay speakers cannot be listed by third-party apps on macOS 27 (the discovery API returns nothing), so **AirPlay…** hands over to the macOS Sound menu. A selected AirPlay device then shows up in the list like any other output.
- Energy: the search for iPhones runs only while the Wi-Fi panel is open, or until a started join ends.
- Energy: Bluetooth connect/disconnect events and the Listening Mode listener run only while their panel is open; the Low Power switch runs one `sudo -n pmset` per tap. Nothing polls. The paired-device list is read once per popover open.
- Diagnostics: `StatusRing --list-audio-apps` (hidden flag) lists the apps currently playing audio. For the debug log run `defaults write com.jurek.statusring appAudioDebug -bool true`, then `log stream --predicate 'subsystem == "com.jurek.statusring"'`.

## Credits

Status Ring is a fork of [DuoBar](https://github.com/Mikeli7666/DuoBar) by Mike Li and contributors, released under the MIT License. Their copyright notice is kept in [LICENSE](LICENSE) and [NOTICE](NOTICE). The names "Status Ring" and "Krosta" are covered by [TRADEMARK.md](TRADEMARK.md), not by the MIT License. All the hard Core Audio, IOKit and CoreWLAN work is theirs; the ring tweaks, system stats and the no-Xcode build are mine.

---

Built by [Jurek Krosta](https://jurekkrosta.com) ("AI Slop - aber richtig").
Need this built for your shop or team? [Contact](https://jurekkrosta.com).
