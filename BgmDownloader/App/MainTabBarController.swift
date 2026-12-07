import BgmCalendar
import UIKit

/// Root tab bar controller: calendar / favorites / sources / settings.
/// Tabs without an implemented module show a placeholder until ready.
final class MainTabBarController: UITabBarController {

    override func viewDidLoad() {
        super.viewDidLoad()
        viewControllers = [
            makeTab(
                rootViewController: CalendarViewController(),
                title: "日历",
                icon: "calendar"
            ),
            makePlaceholderTab(
                title: "收藏",
                icon: "star",
                message: "收藏与管理的番剧，功能待实现。"
            ),
            makePlaceholderTab(
                title: "源",
                icon: "globe",
                message: "管理搜索数据源，功能待实现。"
            ),
            makePlaceholderTab(
                title: "设置",
                icon: "gearshape",
                message: "应用设置，功能待实现。"
            ),
        ]
    }

    private func makeTab(
        rootViewController: UIViewController,
        title: String,
        icon: String
    ) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: rootViewController)
        navigation.tabBarItem = UITabBarItem(
            title: title,
            image: UIImage(systemName: icon),
            selectedImage: UIImage(systemName: icon)
        )
        return navigation
    }

    private func makePlaceholderTab(title: String, icon: String, message: String) -> UINavigationController {
        let placeholder = PlaceholderViewController(title: title, message: message)
        return makeTab(rootViewController: placeholder, title: title, icon: icon)
    }
}
