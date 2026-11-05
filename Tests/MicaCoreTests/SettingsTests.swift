import XCTest
import Foundation
@testable import MicaCore

final class SettingsTests: XCTestCase {
    func testPlainTextShortcutDefaultsToOptionVWithoutChangingExistingDefaults() {
        let settings = MicaSettings()
        XCTAssertEqual(settings.plainTextShortcut, HotkeySetting(keyCode: 9, modifiers: 2048))
        XCTAssertEqual(settings.plainTextShortcut, .plainText)
        XCTAssertEqual(settings.drawerShortcut, .drawer)
        XCTAssertEqual(settings.nextShortcut, .next)
        XCTAssertNotEqual(settings.plainTextShortcut, settings.drawerShortcut)
        XCTAssertNotEqual(settings.plainTextShortcut, settings.nextShortcut)
    }

    func testLegacySettingsKeepCustomPreferencesWhenPlainTextShortcutIsMissing() throws {
        let legacyJSON = Data("""
        {
          "language": "zh-Hans",
          "appearance": "dark",
          "retentionDays": 90,
          "isPaused": true,
          "pausedUntil": 12345,
          "ignoredBundleIDs": ["com.example.private", "com.example.finance"],
          "ignoreConfidential": false,
          "ignoreTransient": false,
          "drawerHeight": 408,
          "compactCards": true,
          "launchAtLogin": true,
          "hasCompletedOnboarding": true,
          "drawerShortcut": {"keyCode": 40, "modifiers": 4096},
          "nextShortcut": {"keyCode": 44, "modifiers": 768},
          "batchSeparator": " · "
        }
        """.utf8)
        var expected = MicaSettings()
        expected.language = "zh-Hans"
        expected.appearance = "dark"
        expected.retentionDays = 90
        expected.isPaused = true
        expected.pausedUntil = Date(timeIntervalSinceReferenceDate: 12345)
        expected.ignoredBundleIDs = ["com.example.private", "com.example.finance"]
        expected.ignoreConfidential = false
        expected.ignoreTransient = false
        expected.drawerHeight = 408
        expected.compactCards = true
        expected.launchAtLogin = true
        expected.hasCompletedOnboarding = true
        expected.drawerShortcut = HotkeySetting(keyCode: 40, modifiers: 4096)
        expected.nextShortcut = HotkeySetting(keyCode: 44, modifiers: 768)
        expected.batchSeparator = " · "

        let migrated = try JSONDecoder().decode(MicaSettings.self, from: legacyJSON)
        XCTAssertEqual(migrated, expected)
        XCTAssertEqual(migrated.plainTextShortcut, .plainText)
    }

    func testCustomPlainTextShortcutRoundTripsWithOtherSettings() throws {
        var settings = MicaSettings()
        settings.plainTextShortcut = HotkeySetting(keyCode: 35, modifiers: 768)
        settings.drawerShortcut = HotkeySetting(keyCode: 9, modifiers: 4352)
        settings.ignoredBundleIDs = []
        settings.retentionDays = 0
        settings.batchSeparator = ""
        settings.pausedUntil = nil
        let data = try JSONEncoder().encode(settings)
        let restored = try JSONDecoder().decode(MicaSettings.self, from: data)
        XCTAssertEqual(restored, settings)
        XCTAssertEqual(restored.plainTextShortcut, HotkeySetting(keyCode: 35, modifiers: 768))
    }

    func testPartialOlderSettingsUseDefaultsForAbsentFields() throws {
        let decoded = try JSONDecoder().decode(MicaSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(decoded, MicaSettings())
    }
}
