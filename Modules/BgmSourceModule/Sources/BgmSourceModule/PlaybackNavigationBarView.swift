#if canImport(UIKit)
import UIKit

/// Standalone fixed-dark navigation bar owned by playback screens so the parent
/// navigation controller's shared bar is never mutated or leaked to other screens.
final class PlaybackNavigationBarView: UIView, UINavigationBarDelegate {
    private let navigationBar = UINavigationBar()
    private let barItem = UINavigationItem()
    private var topInsetConstraint: NSLayoutConstraint!

    var title: String? {
        get { barItem.title }
        set { barItem.title = newValue }
    }

    var leftBarButtonItem: UIBarButtonItem? {
        get { barItem.leftBarButtonItem }
        set { barItem.leftBarButtonItem = newValue }
    }

    var rightBarButtonItem: UIBarButtonItem? {
        get { barItem.rightBarButtonItem }
        set { barItem.rightBarButtonItem = newValue }
    }

    override init(frame: CGRect = .zero) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .dark
        backgroundColor = .black

        navigationBar.overrideUserInterfaceStyle = .dark
        navigationBar.tintColor = .white
        navigationBar.delegate = self
        navigationBar.translatesAutoresizingMaskIntoConstraints = false

        let appearance = UINavigationBarAppearance()
        if #available(iOS 26.0, *) {
            // Keep the bar background transparent on iOS 26+ so dark Liquid Glass
            // controls sit cleanly on the solid black backdrop without a seam.
            appearance.configureWithTransparentBackground()
        } else {
            appearance.configureWithOpaqueBackground()
            appearance.backgroundColor = .black
            appearance.shadowColor = .clear
        }
        appearance.titleTextAttributes = [.foregroundColor: UIColor.white]

        navigationBar.standardAppearance = appearance
        navigationBar.scrollEdgeAppearance = appearance
        navigationBar.compactAppearance = appearance
        navigationBar.compactScrollEdgeAppearance = appearance
        navigationBar.setItems([barItem], animated: false)

        addSubview(navigationBar)
        topInsetConstraint = navigationBar.topAnchor.constraint(equalTo: topAnchor)
        NSLayoutConstraint.activate([
            topInsetConstraint,
            navigationBar.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            navigationBar.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            navigationBar.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateTopSafeAreaInset(_ inset: CGFloat) {
        let clamped = max(0, inset)
        if abs(topInsetConstraint.constant - clamped) > 0.5 {
            topInsetConstraint.constant = clamped
        }
    }

    static func makeBackBarButtonItem(target: AnyObject?, action: Selector) -> UIBarButtonItem {
        let image = UIImage(
            systemName: "chevron.backward",
            withConfiguration: UIImage.SymbolConfiguration(weight: .semibold)
        )
        let item = UIBarButtonItem(image: image, style: .plain, target: target, action: action)
        item.accessibilityLabel = "返回"
        return item
    }

    func position(for bar: UIBarPositioning) -> UIBarPosition {
        .topAttached
    }
}
#endif
