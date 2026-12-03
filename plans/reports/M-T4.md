PASS

# T4 UI report

Files changed: DuoBar/UI/AppVolumePanelView.swift (AllAppsHeaderView, RouteMenuLabel, AppVolumeRowView extracted, plain values and closures; panel wires store), six DuoBar/*.lproj/Localizable.strings (en, ru, uk, th, zh-Hans, zh-Hant), DuoBarTests/PopoverRenderTests.swift (new test testRenderAppVolumeMasterHeaderAndRows, writePNG got dark/inRenders params), DuoBarTests/LocalizationTests.swift (3 keys added to requiredKeys).
Strings added in every language (3 each, plutil lint OK): "All apps", "Set by All apps", "%@ (not connected)". No de.lproj exists.
Menu style: .menuStyle(.button) + .buttonStyle(.plain), because .borderlessButton ignored the secondary color and the width cap.
PNGs (light and dark): /Users/user/Projects/apps/status-ring/build/renders/AppVolume-{master-off,master-on,master-missing}-{light,dark}.png
Scan: devibe_scan --severity high exit 0 (no new UI file).
Tests: 363 executed, 6 skipped, 0 failures (362 before + 1 new).
Not done: live popover check (no build-local, per brief).

## Update after lead review (not-connected suffix)
Label now two parts: name (lineLimit 1, middle truncation, layoutPriority 0) plus suffix (fixedSize, priority 1), same width caps (120 row, 160 header). Key "%@ (not connected)" replaced by "(not connected)" in all six .lproj and requiredKeys (grep: no other use). plutil OK. Tests 363 executed, 0 failures, exit 0. PNGs regenerated; missing render reads "G...SB (not connected)" and "Unplu...dUID (not connected)". Scan exit 0.
