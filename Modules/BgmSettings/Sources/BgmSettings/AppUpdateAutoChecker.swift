// BgmSettings
// Launch-time automatic update check driven by the "自动检查更新" switch.

#if canImport(UIKit)
import BgmLogger
import UIKit

/// Performs the launch-time update check enabled by the "自动检查更新" switch.
public final class AppUpdateAutoChecker {
    private static let logger = BgmLogger.module("BgmSettings")

    private let preferences: AppUpdatePreferences
    private let client: AppUpdateClient
    private let bundle: Bundle

    public init(
        preferences: AppUpdatePreferences = .shared,
        client: AppUpdateClient = AppUpdateClient(),
        bundle: Bundle = .main
    ) {
        self.preferences = preferences
        self.client = client
        self.bundle = bundle
    }

    /// Checks once for an update when the switch is on, presenting an alert only for a newer build.
    ///
    /// An up-to-date result and any failure stay silent.
    @discardableResult
    public func checkOnLaunch(presenter: UIViewController) -> Task<Void, Never>? {
        guard preferences.isAutoCheckEnabled else {
            Self.logger.v("Automatic update check is off; skipping launch check")
            return nil
        }
        guard let currentVersion = InstalledAppVersion.versionString(in: bundle) else {
            Self.logger.w("Skipping launch update check: installed version is unavailable")
            return nil
        }
        let currentBuild = InstalledAppVersion.buildNumber(in: bundle)
        let client = self.client

        return Task { @MainActor in
            do {
                let result = try await client.checkForUpdate(
                    currentVersion: currentVersion,
                    currentBuild: currentBuild
                )
                guard case .updateAvailable(let manifest) = result else {
                    Self.logger.i("Launch update check found no newer build")
                    return
                }
                guard presenter.viewIfLoaded?.window != nil,
                      presenter.presentedViewController == nil else {
                    Self.logger.w("Launch update check found \(manifest.version) but no presenter is available")
                    return
                }
                presenter.present(AppUpdateAlert.updateAvailable(manifest, presenter: presenter), animated: true)
            } catch {
                Self.logger.w("Launch update check failed: \(error.localizedDescription)")
            }
        }
    }
}
#endif
