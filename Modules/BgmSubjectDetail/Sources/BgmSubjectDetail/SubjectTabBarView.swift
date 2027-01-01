// BgmSubjectDetail
// Horizontal tab bar for switching between subject detail sections.

#if canImport(UIKit)
import UIKit

/// Sections displayed in the subject detail tab bar.
enum SubjectDetailTab: Int, CaseIterable {
    case overview = 0
    case wiki = 1
    case statistics = 2
    case comments = 3

    var title: String {
        switch self {
        case .overview: return "概览"
        case .wiki: return "Wiki"
        case .statistics: return "统计"
        case .comments: return "吐槽"
        }
    }

    var placeholderIconName: String {
        switch self {
        case .overview: return "doc.text"
        case .wiki: return "book.closed"
        case .statistics: return "chart.bar"
        case .comments: return "bubble.left.and.bubble.right"
        }
    }

    var placeholderMessage: String {
        "\(title)功能待实现。"
    }
}

/// Four-tab bar with an animated capsule underline indicator below the active tab.
final class SubjectTabBarView: UIView {
    private static let barHeight: CGFloat = 44
    private static let indicatorWidth: CGFloat = 28
    private static let indicatorHeight: CGFloat = 3
    private static let horizontalInset: CGFloat = 32

    var onSelectTab: ((SubjectDetailTab) -> Void)?

    private(set) var selectedTab: SubjectDetailTab = .overview

    private let stackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .fill
        stack.distribution = .equalSpacing
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private let indicatorView: UIView = {
        let view = UIView()
        view.backgroundColor = .tintColor
        view.layer.cornerRadius = SubjectTabBarView.indicatorHeight / 2
        view.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private var buttons: [SubjectDetailTab: UIButton] = [:]
    private var indicatorCenterXConstraint: NSLayoutConstraint?
    private var themeAccentColor: UIColor?
    private var themeInactiveColor: UIColor?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
        selectTab(.overview, animated: false, notify: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        applySelectionAppearance()
    }

    func applyTheme(accentColor: UIColor?, inactiveColor: UIColor?) {
        themeAccentColor = accentColor
        themeInactiveColor = inactiveColor
        applySelectionAppearance()
    }

    func selectTab(_ tab: SubjectDetailTab, animated: Bool) {
        selectTab(tab, animated: animated, notify: false)
    }

    private func setupViews() {
        addSubview(stackView)
        addSubview(indicatorView)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.barHeight),

            stackView.topAnchor.constraint(equalTo: topAnchor),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.horizontalInset),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.horizontalInset),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.indicatorHeight),

            indicatorView.widthAnchor.constraint(equalToConstant: Self.indicatorWidth),
            indicatorView.heightAnchor.constraint(equalToConstant: Self.indicatorHeight),
            indicatorView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        for tab in SubjectDetailTab.allCases {
            let button = makeTabButton(for: tab)
            buttons[tab] = button
            stackView.addArrangedSubview(button)
        }
    }

    private func makeTabButton(for tab: SubjectDetailTab) -> UIButton {
        let button = UIButton(type: .system)
        button.tag = tab.rawValue
        button.setTitle(tab.title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 15, weight: .regular)
        button.titleLabel?.lineBreakMode = .byTruncatingTail
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.addTarget(self, action: #selector(handleTabTapped(_:)), for: .touchUpInside)
        return button
    }

    @objc
    private func handleTabTapped(_ sender: UIButton) {
        guard let tab = SubjectDetailTab(rawValue: sender.tag) else { return }
        guard tab != selectedTab else { return }
        selectTab(tab, animated: true, notify: true)
    }

    private func selectTab(_ tab: SubjectDetailTab, animated: Bool, notify: Bool) {
        selectedTab = tab
        applySelectionAppearance()

        if let targetButton = buttons[tab] {
            indicatorCenterXConstraint?.isActive = false
            let constraint = indicatorView.centerXAnchor.constraint(equalTo: targetButton.centerXAnchor)
            constraint.isActive = true
            indicatorCenterXConstraint = constraint

            if animated {
                UIView.animate(
                    withDuration: 0.22,
                    delay: 0,
                    options: [.curveEaseInOut, .allowUserInteraction]
                ) {
                    self.layoutIfNeeded()
                }
            } else {
                setNeedsLayout()
            }
        }

        if notify {
            onSelectTab?(tab)
        }
    }

    private func applySelectionAppearance() {
        let activeColor = themeAccentColor ?? tintColor ?? .tintColor
        let inactiveColor = themeInactiveColor ?? .secondaryLabel
        indicatorView.backgroundColor = activeColor

        for (item, button) in buttons {
            let isSelected = item == selectedTab
            button.setTitleColor(isSelected ? activeColor : inactiveColor, for: .normal)
            button.titleLabel?.font = .systemFont(
                ofSize: 15,
                weight: isSelected ? .semibold : .regular
            )
            button.accessibilityTraits = isSelected ? [.button, .selected] : [.button]
        }
    }
}
#endif
