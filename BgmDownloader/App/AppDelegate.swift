import BgmCore
import BgmLogger
import BgmSourceModule
import BgmURLRewrite
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    private static let logger = BgmLogger.module("App")

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        BgmLogger.prepareStorage()
        URLRewriteCenter.install(URLRewriteStore.shared)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        Self.logger.i("Application launched (version=\(version), build=\(build))")
        return true
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        SourceNativePlayerOrientation.supportedInterfaceOrientations(for: window)
            ?? (UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait)
    }

    // MARK: UISceneSession Lifecycle

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        return UISceneConfiguration(
            name: "Default Configuration",
            sessionRole: connectingSceneSession.role
        )
    }

    func application(
        _ application: UIApplication,
        didDiscardSceneSessions sceneSessions: Set<UISceneSession>
    ) {
        // Called when the user discards a scene session.
    }
}
