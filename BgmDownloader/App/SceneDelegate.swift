import BgmLogger
import BgmOnboarding
import BgmSettings
import BgmSourceModule
import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    private static let logger = BgmLogger.module("App")

    var window: UIWindow?
    private let onboardingPreferences = OnboardingPreferences.shared
    private let updateAutoChecker = AppUpdateAutoChecker()
    private let moduleUpdatePreferences = AppUpdatePreferences.shared
    private let sourceModuleStore = SourceModuleStore()
    private let sourceUpdateClient = SourceUpdateClient()
    private var launchUpdateCheckTask: Task<Void, Never>?
    private var launchModuleCheckTask: Task<Void, Never>?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else {
            Self.logger.w("Ignoring non-window scene connection")
            return
        }
        let window = UIWindow(windowScene: windowScene)
        let rootTabBar = MainTabBarController()
        window.rootViewController = rootTabBar
        self.window = window
        window.makeKeyAndVisible()
        Self.logger.v("Main window scene connected and made key")

        if onboardingPreferences.hasCompletedOnboarding {
            startLaunchChecks(presenter: rootTabBar)
        } else {
            rootTabBar.onOnboardingFinished = { [weak self, weak rootTabBar] in
                guard let self, let rootTabBar else { return }
                self.startLaunchChecks(presenter: rootTabBar)
            }
        }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        (window?.rootViewController as? MainTabBarController)?.ensureOnboardingPresentedIfNeeded()
    }

    private func startLaunchChecks(presenter: UIViewController) {
        launchUpdateCheckTask = updateAutoChecker.checkOnLaunch(presenter: presenter)
        guard moduleUpdatePreferences.isModuleCheckEnabled else {
            Self.logger.v("Module update check is off; skipping launch check")
            return
        }
        let appCheck = launchUpdateCheckTask
        launchModuleCheckTask?.cancel()
        launchModuleCheckTask = Task { @MainActor [weak self, weak presenter] in
            guard let presenter else { return }
            if let appCheck {
                await appCheck.value
                while presenter.presentedViewController != nil {
                    guard !Task.isCancelled else { return }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
            guard let self else { return }
            await self.checkModulesOnLaunch(presenter: presenter)
        }
    }

    private func checkModulesOnLaunch(presenter: UIViewController) async {
        guard presenter.viewIfLoaded?.window != nil else { return }
        let records = (try? await sourceModuleStore.listSources()) ?? []
        let installedPackages = Set(records.map(\.packageName))
        async let sourceUpdates = sourceUpdateClient.checkForLaunchUpdates(among: records)
        async let recommendations = RecommendedModuleLaunchChecker().check(installedPackages: installedPackages)
        let (updates, newRecommendations) = await (sourceUpdates, recommendations)

        if !updates.isEmpty {
            let accepted = await waitForChoice(
                on: presenter,
                title: "发现模块更新",
                message: updates.map(\.installed.name).joined(separator: "\n"),
                acceptTitle: "立即更新",
                cancelTitle: "稍后"
            )
            if accepted {
                let successful = await sourceUpdateClient.performLaunchUpdates(updates, in: sourceModuleStore)
                (presenter as? MainTabBarController)?.reloadInstalledSources()
                if !successful.isEmpty {
                    _ = await waitForDismissal(
                        on: presenter,
                        title: "模块更新完成",
                        message: successful.map(\.name).joined(separator: "\n")
                    )
                }
            }
        }

        guard !newRecommendations.isEmpty else { return }
        let install = await waitForChoice(
            on: presenter,
            title: "有新模块可以安装",
            message: newRecommendations.map(\.name).joined(separator: "\n"),
            acceptTitle: "安装",
            cancelTitle: "不安装"
        )
        if !install {
            OnboardingPreferences.shared.declineRecommendations(newRecommendations)
            return
        }

        var successfulNames: [String] = []
        for item in newRecommendations {
            guard let url = item.resolvedDownloadURL else {
                Self.logger.e("Recommended module has an invalid download URL: \(item.package)")
                continue
            }
            do {
                _ = try await sourceUpdateClient.downloadAndInstall(
                    from: url,
                    expectedPackageName: item.package,
                    in: sourceModuleStore
                )
                successfulNames.append(item.name)
            } catch {
                Self.logger.e("Recommended module install failed for '\(item.package)'", error: error)
            }
        }
        if !successfulNames.isEmpty {
            (presenter as? MainTabBarController)?.reloadInstalledSources()
            OnboardingPreferences.shared.markRecommendationsInstalled(
                packages: newRecommendations.filter { successfulNames.contains($0.name) }.map(\.package)
            )
            _ = await waitForDismissal(
                on: presenter,
                title: "推荐模块安装完成",
                message: successfulNames.joined(separator: "\n")
            )
        }
    }

    private func waitForChoice(
        on presenter: UIViewController,
        title: String,
        message: String,
        acceptTitle: String,
        cancelTitle: String
    ) async -> Bool {
        guard presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil else { return false }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: cancelTitle, style: .cancel) { _ in
                continuation.resume(returning: false)
            })
            alert.addAction(UIAlertAction(title: acceptTitle, style: .default) { _ in
                continuation.resume(returning: true)
            })
            presenter.present(alert, animated: true)
        }
    }

    private func waitForDismissal(
        on presenter: UIViewController,
        title: String,
        message: String
    ) async -> Bool {
        guard presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil else { return false }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default) { _ in
                continuation.resume(returning: true)
            })
            presenter.present(alert, animated: true)
        }
    }
}
