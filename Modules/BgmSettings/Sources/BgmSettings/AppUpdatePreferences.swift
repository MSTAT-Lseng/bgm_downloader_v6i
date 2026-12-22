// BgmSettings
// Persisted preference for the launch-time automatic update check.

import Foundation

/// Stores whether the app checks for updates once on launch.
public final class AppUpdatePreferences: @unchecked Sendable {
    public static let shared = AppUpdatePreferences(defaults: .standard)

    private static let autoCheckEnabledKey = "BgmSettings.autoCheckUpdate"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Whether the app checks for updates once on launch. Defaults to `true`.
    public var isAutoCheckEnabled: Bool {
        // `bool(forKey:)` reports `false` for a missing key, so read the object to keep the default.
        defaults.object(forKey: Self.autoCheckEnabledKey) as? Bool ?? true
    }

    public func setAutoCheckEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.autoCheckEnabledKey)
    }
}
