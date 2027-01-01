#if canImport(UIKit)
import UIKit

/// Standalone fixed-dark navigation bar owned by playback screens so the parent
/// navigation controller's shared bar is never mutated or leaked to other screens.
final class PlaybackNavigationBarView: UIView, UINavigationBarDelegate {
    private let ambientBackdropView = UIView()
    private let ambientImageView = UIImageView()
    private let blurEffectView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
    private let darkScrimView = UIView()
    private let darkScrimLayer = CAGradientLayer()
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

        ambientBackdropView.clipsToBounds = true
        ambientBackdropView.isUserInteractionEnabled = false
        ambientBackdropView.alpha = 0
        ambientBackdropView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(ambientBackdropView)

        ambientImageView.contentMode = .scaleToFill
        ambientImageView.clipsToBounds = true
        ambientImageView.translatesAutoresizingMaskIntoConstraints = false

        blurEffectView.translatesAutoresizingMaskIntoConstraints = false

        darkScrimLayer.colors = [
            UIColor.black.withAlphaComponent(0.96).cgColor,
            UIColor.black.withAlphaComponent(0.94).cgColor,
        ]
        darkScrimLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        darkScrimLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        darkScrimView.isUserInteractionEnabled = false
        darkScrimView.layer.addSublayer(darkScrimLayer)
        darkScrimView.translatesAutoresizingMaskIntoConstraints = false

        for subview in [ambientImageView, blurEffectView, darkScrimView] {
            ambientBackdropView.addSubview(subview)
            NSLayoutConstraint.activate([
                subview.topAnchor.constraint(equalTo: ambientBackdropView.topAnchor),
                subview.leadingAnchor.constraint(equalTo: ambientBackdropView.leadingAnchor),
                subview.trailingAnchor.constraint(equalTo: ambientBackdropView.trailingAnchor),
                subview.bottomAnchor.constraint(equalTo: ambientBackdropView.bottomAnchor),
            ])
        }
        NSLayoutConstraint.activate([
            ambientBackdropView.topAnchor.constraint(equalTo: topAnchor),
            ambientBackdropView.leadingAnchor.constraint(equalTo: leadingAnchor),
            ambientBackdropView.trailingAnchor.constraint(equalTo: trailingAnchor),
            ambientBackdropView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        navigationBar.overrideUserInterfaceStyle = .dark
        navigationBar.tintColor = .white
        navigationBar.delegate = self
        navigationBar.translatesAutoresizingMaskIntoConstraints = false

        let appearance = UINavigationBarAppearance()
        // Always keep the navigation bar itself transparent so the solid black idle
        // background and live dark frosted-glass backdrop remain visible on all iOS versions.
        appearance.configureWithTransparentBackground()
        appearance.shadowColor = .clear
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

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        darkScrimLayer.frame = darkScrimView.bounds
        CATransaction.commit()
    }

    func updateAmbientImage(_ image: UIImage?) {
        if let image {
            if ambientBackdropView.alpha < 0.01 {
                ambientImageView.image = image
                UIView.animate(
                    withDuration: 0.45,
                    delay: 0,
                    options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
                ) {
                    self.ambientBackdropView.alpha = 1
                }
            } else {
                UIView.transition(
                    with: ambientImageView,
                    duration: 0.35,
                    options: [.transitionCrossDissolve, .allowUserInteraction, .beginFromCurrentState]
                ) {
                    self.ambientImageView.image = image
                }
                ambientBackdropView.alpha = 1
            }
        } else {
            UIView.animate(
                withDuration: 0.35,
                delay: 0,
                options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
            ) {
                self.ambientBackdropView.alpha = 0
            } completion: { [weak self] _ in
                guard let self, self.ambientBackdropView.alpha == 0 else { return }
                self.ambientImageView.image = nil
            }
        }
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
