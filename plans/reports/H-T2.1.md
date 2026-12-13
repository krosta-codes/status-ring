# H-T2.1: wiring and UI of Instant Hotspot

Result: PASS (live check with the real framework still open, CP2 live step).

## Evidence
- `./run-tests.sh` full suite: 475 tests, 6 skipped, 0 failures (baseline 471 + 4 new in `HotspotStoreWiringTests`).
- `./build-local.sh --no-install`: built 2.3.1, signed. Only an old warning in `VolumeStatusRow.swift`.
- Red proof (D10): removed `!nearbyWiFiController.isBusy` in `joinHotspot`, `HotspotStoreWiringTests` failed 3 assertions in `testJoinHotspotIsRefusedWhileTheNearbyControllerIsBusy`, exact reverse edit applied, suite green again.
- Render PNGs (light and dark, 312 pt panel): `plans/reports/cp5/hotspot-*.png`: one-phone, joined (success state), joining, failure, failure-vanished (phone gone, error line still shown), two-phones, long-and-unknown (middle truncation, phone without bars/battery). Looked at them: columns align with nearby rows, details never wrap. A temporary render test produced them and was removed. The truly "current" row (status hotspot + matching SSID) was not rendered: the debug network states have no hotspot; it is covered by `HotspotSections` tests, the row code is the same.

## Changes
- Store: `hotspotProvider`/`hotspotJoiner` init parameters, `instantHotspotController`, one `CoreWLANNearbyWiFiProvider` for scan and join (an injected nearby provider that is also a joiner is used for joining), `startHotspotBrowsing`, `stopHotspotBrowsing`, `joinHotspot`, `isWiFiKnownOff`. Mutual refusal between hotspot join and nearby join/refresh/scan. `onNetworkChanged` (set in init, also covers late success) does `networkService.refresh()` and `refreshAfterCurrentRequest()`.
- No flicker: `acceptNetworkStatus` tells the controller `isOnHotspot` only when the status SSID equals the joined phone's name (if the phone is still listed and the SSID is known); another hotspot the Mac was on before does not clear the success mark.
- Wi-Fi off: `setWiFiPower(false)` success aborts; `setWiFiPower(true)` restarts browsing if the panel is open. Wi-Fi switched off or on outside the app: same through the status callback on a transition (no polling). Debug network override: no browsing, no join.
- View: hotspot section from `HotspotSections.build` (computed once per body), rows outside the scroll view (more than 3 rows: own small scroll area of 3 rows), error line under the rows (also with no rows), disabling rules, accessibility label/value/hint.
- Battery symbols: `battery.0/25/50/75/100` (all available since macOS 12). The `...percent` names are SF Symbols 5 (macOS 14), so not used on the macOS 13 target. `cellularbars` with variableValue is macOS 13.
- Strings: "Hotspot did not turn on", "Hotspot network not found", "%d of 4 bars" in all six languages; th also got "battery %d percent". `requiredKeys` extended, placeholder check for "%d of 4 bars" added.

## Open points
- th lacks many older keys (Current Network, Join network, Joining…, Unable to Join, volume %d percent): falls back to English, pre-existing.
- Disabled rows dim, including the joining row with its spinner (same as nearby rows while busy).
- No model or service file needed a change. `setWiFiPower` is not called in tests.
