import XCTest
@testable import BgmOnboarding

final class BgmOnboardingTests: XCTestCase {
    func testCatalogDecodingAndPlaceholderResolution() throws {
        let json = """
        {
            "stable": [
                {
                    "name": "示例源",
                    "package": "m20.example.com",
                    "versionName": "1.2.3",
                    "versionCode": 123,
                    "compatible": "^1.0.0",
                    "description": "测试描述",
                    "icon": "http://example.com/icon.png",
                    "download": "https://example.com/releases/v${versionName}/example.zip"
                }
            ],
            "beta": [
                {
                    "name": "测试源",
                    "package": "m20.beta.com",
                    "versionName": "0.1.0",
                    "versionCode": 10,
                    "description": "测试版源",
                    "download": "https://example.com/releases/v${versionName}/beta.zip"
                }
            ]
        }
        """.data(using: .utf8)!

        let catalog = try JSONDecoder().decode(PresetModuleCatalog.self, from: json)
        XCTAssertEqual(catalog.stable.count, 1)
        XCTAssertEqual(catalog.beta.count, 1)
        XCTAssertEqual(catalog.allModules.count, 2)
        XCTAssertEqual(
            catalog.stable[0].resolvedDownloadURL?.absoluteString,
            "https://example.com/releases/v1.2.3/example.zip"
        )
        XCTAssertEqual(
            catalog.stable[0].resolvedIconURL?.absoluteString,
            "https://example.com/icon.png"
        )
    }

    func testOnboardingPreferencesPersistence() {
        let suiteName = "BgmOnboardingTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = OnboardingPreferences(defaults: defaults)
        XCTAssertFalse(prefs.hasCompletedOnboarding)
        prefs.markCompleted()
        XCTAssertTrue(prefs.hasCompletedOnboarding)
        prefs.reset()
        XCTAssertFalse(prefs.hasCompletedOnboarding)
    }
}
