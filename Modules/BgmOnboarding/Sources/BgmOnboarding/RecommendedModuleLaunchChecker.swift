import Foundation

/// Fetches recommended modules published since the last successful catalog snapshot.
public struct RecommendedModuleLaunchChecker: Sendable {
    private let client: PresetModuleClient
    private let preferences: OnboardingPreferences

    public init(
        client: PresetModuleClient = PresetModuleClient(),
        preferences: OnboardingPreferences = .shared
    ) {
        self.client = client
        self.preferences = preferences
    }

    public func check(installedPackages: Set<String>) async -> [PresetModuleItem] {
        do {
            let catalog = try await client.fetchCatalog()
            return preferences.filteredNewRecommendations(in: catalog, installedPackages: installedPackages)
        } catch {
            BgmOnboarding.logger.e("Launch recommended module check failed", error: error)
            return []
        }
    }
}
