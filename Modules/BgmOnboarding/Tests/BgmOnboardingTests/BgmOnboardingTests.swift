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

    func testInstallStateComparison() {
        let item = PresetModuleItem(
            name: "示例源",
            package: "m20.example.com",
            versionName: "2.0.0",
            versionCode: 200,
            description: "测试",
            download: "https://example.com/v${versionName}/example.zip"
        )

        XCTAssertEqual(item.installState(installed: nil), .notInstalled)
        XCTAssertTrue(item.installState(installed: nil).isSelectable)

        let older = InstalledPresetModuleInfo(package: item.package, versionName: "1.0.0", versionCode: 100)
        XCTAssertEqual(item.installState(installed: older), .updateAvailable(installedVersionName: "1.0.0"))
        XCTAssertTrue(item.installState(installed: older).isSelectable)

        let same = InstalledPresetModuleInfo(package: item.package, versionName: "2.0.0", versionCode: 200)
        XCTAssertEqual(item.installState(installed: same), .upToDate(installedVersionName: "2.0.0"))
        XCTAssertFalse(item.installState(installed: same).isSelectable)

        let newer = InstalledPresetModuleInfo(package: item.package, versionName: "3.0.0", versionCode: 300)
        XCTAssertEqual(item.installState(installed: newer), .upToDate(installedVersionName: "3.0.0"))
        XCTAssertFalse(item.installState(installed: newer).isSelectable)
    }

    func testRecommendedCatalogBaselineAndDeclinePersistence() {
        let suite = "BgmOnboardingRecommendations.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = OnboardingPreferences(defaults: defaults)
        let first = PresetModuleCatalog(stable: [
            PresetModuleItem(name: "旧源", package: "old", versionName: "1", versionCode: 1, description: "", download: "https://example.com/old.zip")
        ])
        XCTAssertTrue(preferences.newRecommendations(in: first, installedPackages: []).isEmpty)

        let second = PresetModuleCatalog(stable: [
            first.stable[0],
            PresetModuleItem(name: "新源", package: "new", versionName: "1", versionCode: 1, description: "", download: "https://example.com/new.zip")
        ])
        XCTAssertEqual(preferences.newRecommendations(in: second, installedPackages: []).map(\.package), ["new"])
        preferences.declineRecommendations([second.stable[1]])
        let third = PresetModuleCatalog(stable: second.stable + [
            PresetModuleItem(name: "又一源", package: "newer", versionName: "1", versionCode: 1, description: "", download: "https://example.com/newer.zip")
        ])
        XCTAssertEqual(preferences.filteredNewRecommendations(in: third, installedPackages: []).map(\.package), ["newer"])
    }
}
