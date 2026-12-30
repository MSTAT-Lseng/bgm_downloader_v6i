import XCTest
@testable import BgmCore

final class BgmCoreTests: XCTestCase {
    func testPlaybackPreferencesDefaultsAndPersistence() {
        let suite = "BgmCoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let center = NotificationCenter()
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = PlaybackPreferences(defaults: defaults, notificationCenter: center)
        XCTAssertEqual(preferences.longPressPlaybackRate, .x2)
        XCTAssertEqual(preferences.doubleTapSeekDuration, .seconds10)

        var notifications = 0
        let token = center.addObserver(
            forName: PlaybackPreferences.didChangeNotification,
            object: preferences,
            queue: nil
        ) { _ in
            notifications += 1
        }
        defer { center.removeObserver(token) }

        preferences.setLongPressPlaybackRate(.x3)
        XCTAssertEqual(notifications, 1)
        let restored = PlaybackPreferences(defaults: defaults, notificationCenter: center)
        XCTAssertEqual(restored.longPressPlaybackRate, .x3)
        XCTAssertEqual(restored.doubleTapSeekDuration, .seconds10)

        preferences.setDoubleTapSeekDuration(.seconds45)
        XCTAssertEqual(notifications, 2)
        XCTAssertEqual(restored.longPressPlaybackRate, .x3)
        XCTAssertEqual(restored.doubleTapSeekDuration, .seconds45)

        defaults.set(9.0, forKey: "BgmCore.playback.longPressRate")
        defaults.set(17, forKey: "BgmCore.playback.doubleTapSeekSeconds")
        XCTAssertEqual(restored.longPressPlaybackRate, .defaultRate)
        XCTAssertEqual(restored.doubleTapSeekDuration, .defaultDuration)
    }
}
