PASS

# M-T1: master key, ownership, row label (Status Ring)

Files touched: DuoBar/Models/AppAudioSettings.swift, DuoBar/Models/AppAudioOwnership.swift, DuoBarTests/AppAudioTests.swift. No git commands run.

## Signatures
- AppAudioSettingsStore: static masterKey = "appAudioMaster", masterExcludeKey = "appAudioMasterExclude", defaultMasterExclude; loadMaster() -> String? (empty = nil); saveMaster(_ uid: String?) (nil/empty removes key, posts notification); loadMasterExclude() -> [String] (default when absent).
- AppAudioOwnership.owner(setting:defaultOutputUID:deviceExists:handoff:master: String? = nil, bundleID: String? = nil, masterExcludePrefixes: [String] = []) -> AppAudioOwner
- AppAudioOwnership.masterEngineTarget(master:defaultOutputUID:deviceExists:handoff:) -> String?
- AppAudioOwnership.routeLabel(setting:master:outputs: [(uid: String, name: String)], deviceExists:) -> RouteLabel
  - struct RouteLabel { kind: RouteLabelKind; overridden: Bool }; enum RouteLabelKind { default, device(name:), missing(name:) } (missing shows name from outputs, else the UID)
- AppAudioOwnership.masterExclusion(processes: [MasterProcess], ownPID:, tascamBundle:, excludePrefixes:, appsWithEngine: Set<String>) -> [AudioObjectID]
  - struct MasterProcess { objectID, pid, bundleID: String?, groupBundleID: String? }
- Helpers: isMasterExcluded(bundleID:prefixes:), masterActive(master:deviceExists:), masterIsHandoffDefault(master:defaultOutputUID:handoff:)
- TascamVolume bundle: com.jurek.tascamvolume (AppAudioGrouping.tascamBundleID, reused in tests).

## Tests
AppAudioTests: 34 executed, 0 failures (15 existing unchanged + 19 new). Full ./run-tests.sh: 362 executed, 6 skipped, 0 failures, exit 0 (343 before + 19 new).
New: testOwnershipMaster{OffIsOldBehavior,RouteOnlyIsUntouched,VolumeOrMuteGoesToMaster,MissingFallsBack,IsHandoffDefault,HandoffDefaultElsewhere,ExcludedAppKeepsOldResult}, testMasterEngineTargetCases, testMasterEngineTargetMissing, testRouteLabel{Default,Device,MissingUsesNameOrUID,Overridden,MasterMissingShowsPerApp}, testMasterExclusionSkipsOwnPID, testMasterExclusionRules, testMasterRoundTrip, testMasterExcludeDefaultAndOverride, testMasterDoesNotTouchAppAudio.

## Red-green
- AC1: in routeLabel the routed guard made always-false (`..., false else`), so every routed setting returns default. RED exit 65: testRouteLabelDevice, testRouteLabelMissingUsesNameOrUID, testRouteLabelMasterMissingShowsPerApp. Reverse edit applied: GREEN exit 0 (34 tests).
  Note: testRouteLabelOverridden stayed green under this change because the master branch returns before that guard; the plan's red change "return overridden: false" would hit it.
- AC7: masterActive's `return deviceExists(master)` replaced with `return true`. RED exit 65: testMasterEngineTargetMissing, testOwnershipMasterMissingFallsBack, testRouteLabelMasterMissingShowsPerApp. Reverse edit applied: GREEN exit 0.

## Deviations
- The deviceExists(master) check lives in the shared helper masterActive, used by owner, masterEngineTarget and routeLabel.
- masterExclusion takes [MasterProcess] struct instead of a tuple.
- Master key constants live in AppAudioSettingsStore (PreferenceKeys not touched).
- ./run-tests.sh exits 1 silently when xcodebuild fails to compile (grep for "Executed" finds nothing); check build/xctest.log.
