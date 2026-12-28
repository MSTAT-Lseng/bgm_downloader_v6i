// BgmSettings
// Persisted preferences for launch-time update checks.

import Foundation

/// Stores independent preferences for app and source module updates.
public final class AppUpdatePreferences: @unchecked Sendable {
    public static let shared = AppUpdatePreferences(defaults: .standard)

    private static let autoCheckEnabledKey = "BgmSettings.autoCheckUpdate"
    private static let moduleCheckEnabledKey = "BgmSettings.checkModuleUpdates"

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

    /// Controls both installed source updates and new recommendations.
    public var isModuleCheckEnabled: Bool {
        defaults.object(forKey: Self.moduleCheckEnabledKey) as? Bool ?? true
    }

    public func setModuleCheckEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.moduleCheckEnabledKey)
    }
}
