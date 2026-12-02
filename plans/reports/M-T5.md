PASS (live AC8/AC9 and the idle-sleep re-check unverified: need the US-4x4 plugged in)

# M-T5 TascamVolume master resolver

Changed files (repo /Users/user/Projects/apps/tascam-volume):
- Sources/TascamVolume/PerAppSettings.swift: readMaster(), readMasterExclude(), defaultMasterExclude, pure effectiveRoute, masterAway, routedByMaster (D7 sorting helper).
- Sources/TascamVolume/GainEngine.swift (currentExclusions): D6 clears routes via effectiveRoute; D7 branch sends non-self, non-excluded, non-master-excluded processes to routed (out of main tap and zone 2) when masterAway and interface is default; guards run when a master is set even with empty appAudio (review 9); master state in the rebuild signature; 0.3 s gain re-read in updatePerAppGains (review 12).
- Sources/TascamVolume/CoreAudioHelpers.swift: CA.device(uid:).
- Sources/TascamVolume/Controller.swift line 63: "idleSleepSeconds": 0 (comment updated). Only the default dictionary changed.
- Package.swift: testTarget TascamVolumeTests.
- Tests/TascamVolumeTests/MasterTests.swift: 6 tests (AC8, AC9, master nil, master missing, master not interface, default exclude list).
- README.md: Energy rewritten (sleep off by default, opt-in command, known leak, existing user value kept); Per-app section got the master paragraph.

Tests: `DEVELOPER_DIR=... swift test` 6 tests, 0 failures. `./build.sh` green (build only, not installed). `grep '"idleSleepSeconds": 0'` matches line 63. No em or en dashes in touched files.

Red-green:
1. effectiveRoute ignoring master: testMasterIsInterfaceClearsRoutes failed (3 XCTAssertNil failures), restored, green.
2. masterAway returning false: testMasterAwayRoutesEverything failed (line 17), restored (diff against backup identical), green.

Review 12 / notification: Controller.swift (read-only) handles com.jurek.statusring.appAudioChanged by updatePerAppGains() plus scheduleReconcile(), which already waits 0.3 s and reads with CFPreferencesAppSynchronize (readMaster and read() both synchronize). The notification name does not depend on the key, so a master-only change fires it as long as Status Ring posts it (T-side, not verifiable here). Added a 0.3 s second gain read in updatePerAppGains.

Deviations / notes:
- Executable target is importable with @testable; no library split needed.
- The sorting itself in GainEngine is not unit tested (needs live CoreAudio); the extracted routedByMaster helper is what the tests cover.
- D7 only applies while interface is default (masterTakesOver = away && interfaceIsDefault); masterAway itself stays pure per spec.
- Not installed, app not restarted, no git commands run.
