import BgmLogger
import BgmOnboarding
import BgmSettings
import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    private static let logger = BgmLogger.module("App")

    var window: UIWindow?
    private let onboardingPreferences = OnboardingPreferences.shared
    private let updateAutoChecker = AppUpdateAutoChecker()
    private var launchUpdateCheckTask: Task<Void, Never>?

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
            launchUpdateCheckTask = updateAutoChecker.checkOnLaunch(presenter: rootTabBar)
        } else {
            rootTabBar.onOnboardingFinished = { [weak self, weak rootTabBar] in
                guard let self, let rootTabBar else { return }
                self.launchUpdateCheckTask = self.updateAutoChecker.checkOnLaunch(presenter: rootTabBar)
            }
        }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        (window?.rootViewController as? MainTabBarController)?.ensureOnboardingPresentedIfNeeded()
    }
}
