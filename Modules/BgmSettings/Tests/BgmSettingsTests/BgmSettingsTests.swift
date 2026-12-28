import XCTest
@testable import BgmSettings

final class BgmSettingsTests: XCTestCase {
    func testLaunchChecksDefaultOnAndPersistIndependently() {
        let suite = "BgmSettingsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppUpdatePreferences(defaults: defaults)
        XCTAssertTrue(preferences.isAutoCheckEnabled)
        XCTAssertTrue(preferences.isModuleCheckEnabled)

        preferences.setModuleCheckEnabled(false)
        let restored = AppUpdatePreferences(defaults: defaults)
        XCTAssertFalse(restored.isModuleCheckEnabled)
        XCTAssertTrue(restored.isAutoCheckEnabled)

        restored.setAutoCheckEnabled(false)
        restored.setModuleCheckEnabled(true)
        XCTAssertTrue(preferences.isModuleCheckEnabled)
        XCTAssertFalse(preferences.isAutoCheckEnabled)
    }
}
