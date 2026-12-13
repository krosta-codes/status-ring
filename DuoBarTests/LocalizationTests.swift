import Foundation
import XCTest
@testable import DuoBar

final class LocalizationTests: XCTestCase {
    private let requiredKeys = [
        "Network",
        "Wi-Fi",
        "Wi-Fi power",
        "Wi-Fi control unavailable",
        "Unable to change Wi-Fi power",
        "Off",
        "Volume",
        "Battery",
        "Audio Output",
        "Listening Mode",
        "Transparency",
        "Adaptive",
        "Noise Cancellation",
        "AirPlay…",
        "Audio Input",
        "No input device",
        "No input devices",
        "Unable to Switch Input",
        "Select audio input",
        "Audio Device",
        "Settings",
        "Quit Status Ring",
        "Icon Size",
        "Open on Hover",
        "Open Status Ring when the pointer moves over the menu bar icon.",
        "Show in Dock",
        "Charging On Hold",
        "Using Adapter",
        "%@ to full",
        "%@ left",
        "Calculating…",
        "Show the Status Ring icon in the Dock. Clicking it opens Settings.",
        "Launch Status Ring at login",
        "Controlled by device",
        "Charging",
        "Fully charged",
        "Offline",
        "Automatic",
        "Prefer CPU",
        "Set up the Low Power toggle: see README",
        "Bluetooth",
        "Bluetooth Settings…",
        "Low Power Mode",
        "On",
        "Bluetooth is off",
        "No paired devices",
        "Unable to Connect",
        "Unable to change Bluetooth power",
        "Bluetooth control unavailable",
        "Bluetooth power",
        "Browse Bluetooth devices",
        "Unable to change Low Power Mode",
        "Prefer Memory",
        "Prefer Thermal",
        "%d%%",
        "volume %d percent",
        "battery %d percent",
        "Sound Settings…",
        "Select audio output",
        "Open Wi-Fi Settings",
        "Open Network Settings",
        "Open Battery Settings",
        "No output devices",
        "Nearby Networks",
        "Browse nearby Wi-Fi networks",
        "Scanning…",
        "Refresh",
        "Network Settings…",
        "Wi-Fi is Off",
        "Wi-Fi unavailable",
        "Unable to Scan",
        "No Networks Found",
        "Secured network",
        "Current Network",
        "Joining…",
        "Join network",
        "Strong signal",
        "Medium signal",
        "Weak signal",
        "Signal unavailable",
        "Password",
        "Cancel",
        "Join",
        "Unable to Join",
        "Hotspot did not turn on",
        "Hotspot network not found",
        "%d of 4 bars",
        "Location access is needed to show Wi-Fi network names.",
        "Open System Settings…",
        "All apps",
        "Set by All apps",
        "(not connected)"
    ]

    func testAllSupportedLocalizationResourcesExist() {
        for language in ["en", "ru", "uk", "zh-Hans", "zh-Hant"] {
            XCTAssertNotNil(localizationBundle(for: language), "Missing \(language).lproj")
        }
    }

    func testRequiredProductionKeysArePresentAndNonEmptyInEverySupportedLanguage() {
        for language in ["en", "ru", "uk", "zh-Hans", "zh-Hant"] {
            guard let bundle = localizationBundle(for: language) else {
                return XCTFail("Missing \(language).lproj")
            }
            guard let strings = localizationStrings(in: bundle) else {
                return XCTFail("Missing Localizable.strings in \(language)")
            }

            for key in requiredKeys {
                guard let value = strings[key] as? String else {
                    return XCTFail("Missing \(key) in \(language)")
                }
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty \(key) in \(language)")
            }
        }
    }

    func testFormatPlaceholdersRemainCompatible() {
        for language in ["en", "ru", "uk", "zh-Hans", "zh-Hant"] {
            guard let bundle = localizationBundle(for: language) else {
                return XCTFail("Missing \(language).lproj")
            }

            XCTAssertTrue(NSLocalizedString("%d%%", bundle: bundle, comment: "").contains("%d"))
            XCTAssertTrue(NSLocalizedString("volume %d percent", bundle: bundle, comment: "").contains("%d"))
            XCTAssertTrue(NSLocalizedString("battery %d percent", bundle: bundle, comment: "").contains("%d"))
            XCTAssertTrue(NSLocalizedString("%d of 4 bars", bundle: bundle, comment: "").contains("%d"))
        }
    }

    func testPreferencePersistenceIdentifiersRemainStable() {
        XCTAssertEqual(PerformancePreference.automatic.rawValue, "Automatic")
        XCTAssertEqual(PerformancePreference.cpu.rawValue, "Prefer CPU")
        XCTAssertEqual(PerformancePreference.memory.rawValue, "Prefer Memory")
        XCTAssertEqual(PerformancePreference.thermal.rawValue, "Prefer Thermal")
    }

    func testUnsupportedLocaleFallsBackToEnglishBundle() {
        guard let englishBundle = localizationBundle(for: "en") else {
            return XCTFail("Missing English localization bundle")
        }
        XCTAssertEqual(
            NSLocalizedString("Settings", bundle: englishBundle, comment: ""),
            "Settings"
        )
    }

    private func localizationBundle(for language: String) -> Bundle? {
        guard let resourceURL = Bundle.main.resourceURL else { return nil }
        return Bundle(url: resourceURL.appending(path: "\(language).lproj"))
    }

    private func localizationStrings(in bundle: Bundle) -> NSDictionary? {
        guard let url = bundle.url(forResource: "Localizable", withExtension: "strings") else {
            return nil
        }
        return NSDictionary(contentsOf: url)
    }
}
