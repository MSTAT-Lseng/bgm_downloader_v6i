import BgmLogger
import BgmSettings
import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    private static let logger = BgmLogger.module("App")

    var window: UIWindow?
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
        window.rootViewController = MainTabBarController()
        self.window = window
        window.makeKeyAndVisible()
        Self.logger.v("Main window scene connected and made key")

        if let rootViewController = window.rootViewController {
            launchUpdateCheckTask = updateAutoChecker.checkOnLaunch(presenter: rootViewController)
        }
    }
}
