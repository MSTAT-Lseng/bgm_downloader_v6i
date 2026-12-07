import UIKit

/// Root tab bar controller: calendar / favorites / sources / settings.
/// Each tab currently shows a placeholder and will be replaced with its
/// module entry point once the module is implemented.
final class MainTabBarController: UITabBarController {

    override func viewDidLoad() {
        super.viewDidLoad()
        viewControllers = [
            makeTab(
                title: "日历",
                icon: "calendar",
                message: "按日期查看番剧更新，功能待实现。"
            ),
            makeTab(
                title: "收藏",
                icon: "star",
                message: "收藏与管理的番剧，功能待实现。"
            ),
            makeTab(
                title: "源",
                icon: "globe",
                message: "管理搜索数据源，功能待实现。"
            ),
            makeTab(
                title: "设置",
                icon: "gearshape",
                message: "应用设置，功能待实现。"
            ),
        ]
    }

    private func makeTab(title: String, icon: String, message: String) -> UINavigationController {
        let placeholder = PlaceholderViewController(title: title, message: message)
        let navigation = UINavigationController(rootViewController: placeholder)
        navigation.tabBarItem = UITabBarItem(
            title: title,
            image: UIImage(systemName: icon),
            selectedImage: UIImage(systemName: icon)
        )
        return navigation
    }
}
