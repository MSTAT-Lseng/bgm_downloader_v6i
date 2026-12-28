// BgmOnboarding
// Persisted state tracking whether the user has finished the first-launch onboarding flow.

import Foundation

/// Persists onboarding completion and the history of recommended modules.
public final class OnboardingPreferences: @unchecked Sendable {
    public static let shared = OnboardingPreferences(defaults: .standard)

    private static let completedKey = "BgmOnboarding.hasCompletedOnboarding"
    private static let knownPackagesKey = "BgmOnboarding.knownPresetPackages"
    private static let pendingPackagesKey = "BgmOnboarding.pendingPresetPackages"
    private static let ignoredPackagesKey = "BgmOnboarding.ignoredPresetPackages"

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

    /// Package identity survives version changes, channel changes and removal from the catalog.
    public func rememberRecommendations(_ items: [PresetModuleItem]) {
        let previous = defaults.stringArray(forKey: Self.knownPackagesKey)
        var known = Set(previous ?? [])
        known.formUnion(items.map(\.package))
        if Set(previous ?? []) != known {
            defaults.set(known.sorted(), forKey: Self.knownPackagesKey)
        }
    }

    /// A missing snapshot means an upgrade or an unavailable catalog during onboarding.
    func establishBaselineIfNeeded(_ catalog: PresetModuleCatalog) {
        if defaults.object(forKey: Self.knownPackagesKey) == nil {
            rememberRecommendations(catalog.allModules)
        }
    }

    public func newRecommendations(
        in catalog: PresetModuleCatalog,
        installedPackages: Set<String>
    ) -> [PresetModuleItem] {
        guard defaults.object(forKey: Self.knownPackagesKey) != nil else {
            rememberRecommendations(catalog.allModules)
            return []
        }
        let known = Set(defaults.stringArray(forKey: Self.knownPackagesKey) ?? [])
        var pending = Set(defaults.stringArray(forKey: Self.pendingPackagesKey) ?? [])
        let ignored = Set(defaults.stringArray(forKey: Self.ignoredPackagesKey) ?? [])
        let newItems = catalog.allModules.filter {
            (pending.contains($0.package) || !known.contains($0.package)) &&
            !ignored.contains($0.package) &&
            !installedPackages.contains($0.package)
        }
        rememberRecommendations(catalog.allModules)
        pending.formUnion(newItems.map(\.package))
        pending.subtract(installedPackages)
        defaults.set(pending.sorted(), forKey: Self.pendingPackagesKey)
        return newItems
    }

    public func declineRecommendations(_ items: [PresetModuleItem]) {
        var ignored = Set(defaults.stringArray(forKey: Self.ignoredPackagesKey) ?? [])
        ignored.formUnion(items.map(\.package))
        var pending = Set(defaults.stringArray(forKey: Self.pendingPackagesKey) ?? [])
        pending.subtract(items.map(\.package))
        defaults.set(ignored.sorted(), forKey: Self.ignoredPackagesKey)
        defaults.set(pending.sorted(), forKey: Self.pendingPackagesKey)
    }

    public func markRecommendationsInstalled(packages: [String]) {
        var pending = Set(defaults.stringArray(forKey: Self.pendingPackagesKey) ?? [])
        pending.subtract(packages)
        defaults.set(pending.sorted(), forKey: Self.pendingPackagesKey)
    }

    public func filteredNewRecommendations(
        in catalog: PresetModuleCatalog,
        installedPackages: Set<String>
    ) -> [PresetModuleItem] {
        let ignored = Set(defaults.stringArray(forKey: Self.ignoredPackagesKey) ?? [])
        return newRecommendations(in: catalog, installedPackages: installedPackages)
            .filter { !ignored.contains($0.package) }
    }
}
