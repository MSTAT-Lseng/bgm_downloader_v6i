// BgmOnboarding
// Persisted state tracking whether the user has finished the first-launch onboarding flow.

import Foundation

/// Persists whether the first-launch onboarding sheet has been completed.
public final class OnboardingPreferences: @unchecked Sendable {
    public static let shared = OnboardingPreferences(defaults: .standard)

    private static let completedKey = "BgmOnboarding.hasCompletedOnboarding"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Returns `true` after the user completes or skips onboarding; defaults to `false`.
    public var hasCompletedOnboarding: Bool {
        defaults.bool(forKey: Self.completedKey)
    }

    /// Marks the onboarding flow as completed so it will not be shown again on launch.
    public func markCompleted() {
        defaults.set(true, forKey: Self.completedKey)
    }

    /// Clears the persisted onboarding completion flag.
    public func reset() {
        defaults.removeObject(forKey: Self.completedKey)
    }
}
