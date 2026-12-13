# H-T1.2 Service and join

PASS.

- Files: DuoBar/Services/InstantHotspotService.swift (new), DuoBarTests/InstantHotspotServiceTests.swift (new), DuoBar/Services/NearbyWiFiService.swift (join, HotspotJoinAttempt, HotspotJoinCancelFlag).
- `./run-tests.sh InstantHotspotServiceTests`: 28 tests, 0 failures (first run and final run).
- Red proof 1: start returns true for a nil session -> testNilSessionMeansNotStartedAndUnavailable failed. Undone.
- Red proof 2: removed the cancel check right before associate -> testJoinCancelRightBeforeAssociateSkipsAssociate failed (associate was called). Undone.
- `./build-local.sh --no-install` (other SDK): built StatusRing.app 2.3.1, no errors.
- Xcode project uses synchronized groups, so no pbxproj edit was needed.

Open points
- Real SFRemoteHotspotSession is not exercised by tests (fakes only); property types batteryLife/signalStrength are read as NSNumber.
- Device callbacks hop to main with Task { @MainActor }, FIFO in practice but not formally ordered.
- Join provider path (CoreWLAN) is only covered through the pure helper, not run against Wi-Fi.
