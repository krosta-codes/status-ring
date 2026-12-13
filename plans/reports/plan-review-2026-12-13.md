# Plan review: instant-hotspot (2026-12-13)

Verdict: ISSUES (fixable in plan text; no blocker found).

## High
1. Block bridging missing (crash risk). D2 says "with a block (AnyObject?, AnyObject?)" but `perform(_:with:with:)` needs an Objective-C block. A Swift closure cast `as AnyObject` is not a block; Sharing calls it and the app dies with EXC_BAD_ACCESS (not catchable). Plan text: "Pass the handler as `unsafeBitCast(h as @convention(block) (AnyObject?, AnyObject?) -> Void, to: AnyObject.self)`; keep it referenced until it fires." Same for D5: guard `session.responds(to:)` for setDelegate:, startBrowsing, stopBrowsing, enableRemoteHotspotForDevice:withCompletionHandler: too (an unknown selector via `perform` raises an uncatchable exception). Keep the delegate object strongly (session.delegate is weak); plan only says "keeps the completion block alive".
2. `deviceIdentifier` is unverified. D7 uses it as row ID, but browse.swift:12 reads only deviceName, model, batteryLife, signalStrength, networkType, group, hasDuplicates and says "Identifier left out on purpose"; browse-output.txt has no identifier. Add to T0.2: print whether `responds(to: deviceIdentifier)` and its class; fallback ID = model + name + index.
3. Join runs past the 45 s limit. D3 puts 5 scans x 2 s plus a blocking `associate` on the serial queue (NearbyWiFiService.swift:68 pattern). The controller timeout ends the UI with failure, but the queued job still associates later: Mac jumps onto the hotspot after "failure". Fix text: "The joiner checks a cancel flag/generation before each scan attempt and before `associate`; timeout and stop set it." Also give per-phase budgets (enable 2 x ?, scan 10 s, associate ?) summing under 45 s.
4. Scan and join share a queue only if it is the same instance. SystemStatusStore.swift:71-73 builds `CoreWLANNearbyWiFiProvider()` inline. T2.1 must say: "create one instance, pass it as NearbyWiFiProviding and HotspotNetworkJoining".
5. No mutual exclusion between the hotspot join and nearby-network actions. `NearbyWiFiController.isBusy` (NearbyWiFi.swift:167) knows nothing of hotspot state; row buttons are `.disabled(controller.isBusy)` (NearbyWiFiView.swift:~226), refresh button likewise. User can click a normal network or refresh mid-join. Add: "view disables all rows and refresh while hotspot state is joining; store.joinHotspot refuses while nearby is busy".
6. Browsing proven only from a CLI run under Terminal (TCC context of Terminal). In the app bundle Bluetooth/Local Network consent may differ. AC1 live check covers it, but add to CP0: run browse from the signed spike bundle too.

## Medium
7. Existing tests: NearbyWiFiTests.swift:11,15,24 call `NearbyWiFiSections.split`; plan builds `HotspotSections.build` and never says keep/replace. Text: "Keep NearbyWiFiSections; HotspotSections calls it." NearbyWiFiTests.swift and LocalizationTests.swift are in no task's file list (T2.1 must list LocalizationTests `requiredKeys`).
8. CP1 worktrees: the lead writes protocols into InstantHotspot.swift, which agent A owns; worktrees branch from HEAD, so the stub must be committed first. Types also needed up front but undefined: `HotspotCredentials` fields (ssid, password, channel), `InstantHotspotDevice` init, error enum. Who merges the two worktrees is unsaid. Agents "run no build", so compile errors surface first at lead merge, not "first time".
9. Retry ownership is double: T1.1 controller "join with retry" and D3 service scan retry (5 x 2 s). State: service retries scanning, controller retries enable only.
10. AC6 test with an object lacking selectors, if the guard is removed, raises NSUnknownKeyException and kills the test host (whole run red/aborted, count lost), not one red test. Say so, or run that test class alone (`./run-tests.sh InstantHotspotTests`). No owner for service tests: T1.2 lists no test file and no injectable factory.
11. AC7: custom `description` only covers `String(describing:)`; `dump`/Mirror/`debugDescription` still leak. Add CustomDebugStringConvertible and "never log the SFRemoteHotspotInfo object or NSError userInfo".
12. After join success the row may flip back to an ordinary row until `status.network.hotspot == .wifi` updates (path monitor lag). Keep controller state success(id) to show the check meanwhile.
13. onDisappear is not proven to fire when the popover closes: the only precedent is BluetoothPanelView (StatusPopoverView.swift:535-536); AC5 test 4 (log "Stopped browsing") is the proof, make it a CP2 gate. Add a kill switch/defaults off switch and macOS-version gate (only 27.2.1 verified); Battery First asks for a README off switch.

## Low
- Line refs verified: StatusPopoverView:488, SystemStatusStore 71/252/340/405/416, NearbyWiFiTests:326 all correct. Target: Swift 5, strict concurrency minimal, macOS 13; `MainActor.assumeIsolated` already used in repo, no compile issue seen. Synchronized folders and `find` claim confirmed.
- T2.1 lists no localization key names; "Personal Hotspot" already exists in all five languages.
- Battery symbol name not specified (check BatteryStatusRow).

## Goal / completeness
Serves the goal; ACs map to tests except AC2/AC4 live paths. Safety of network loss: join scans before associate (good), but see #3.
