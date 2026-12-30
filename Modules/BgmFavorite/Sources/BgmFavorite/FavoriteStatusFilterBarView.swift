// BgmFavorite
// Horizontal scrollable filter bar for filtering favorites by collection status.

#if canImport(UIKit)
import UIKit

/// Scrollable row of pill buttons for selecting a `FavoriteFilter`.
final class FavoriteStatusFilterBarView: UIView {
    private static let barHeight: CGFloat = 48
    private static let horizontalInset: CGFloat = 16
    private static let chipSpacing: CGFloat = 8

    var onSelectFilter: ((FavoriteFilter) -> Void)?

    private(set) var selectedFilter: FavoriteFilter = .all

    private let scrollView: UIScrollView = {
        let view = UIScrollView()
        view.showsHorizontalScrollIndicator = false
        view.showsVerticalScrollIndicator = false
        view.alwaysBounceHorizontal = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let stackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = FavoriteStatusFilterBarView.chipSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private let separatorView: UIView = {
        let view = UIView()
        view.backgroundColor = .separator
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let filters = FavoriteFilter.allFilters
    private var buttons: [FavoriteFilter: (button: UIButton, minimumWidth: NSLayoutConstraint)] = [:]
    private var counts: [FavoriteFilter: Int] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
        updateButtonStyles()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Updates displayed item counts per filter.
    func updateCounts(_ counts: [FavoriteFilter: Int]) {
        self.counts = counts
        updateButtonStyles()
    }

    /// Programmatically selects a filter without emitting `onSelectFilter`.
    func selectFilter(_ filter: FavoriteFilter, animated: Bool) {
        selectFilter(filter, animated: animated, notify: false)
    }

    private func setupViews() {
        backgroundColor = .systemBackground
        addSubview(scrollView)
        addSubview(separatorView)
        scrollView.addSubview(stackView)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.barHeight),

            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: separatorView.topAnchor),

            stackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stackView.leadingAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: Self.horizontalInset
            ),
            stackView.trailingAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -Self.horizontalInset
            ),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stackView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),

            separatorView.leadingAnchor.constraint(equalTo: leadingAnchor),
            separatorView.trailingAnchor.constraint(equalTo: trailingAnchor),
            separatorView.bottomAnchor.constraint(equalTo: bottomAnchor),
            separatorView.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale),
        ])

        for (index, filter) in filters.enumerated() {
            let button = makeFilterButton(for: filter, tag: index)
            let minimumWidth = button.widthAnchor.constraint(greaterThanOrEqualToConstant: 0)
            minimumWidth.isActive = true
            buttons[filter] = (button, minimumWidth)
            stackView.addArrangedSubview(button)
        }
    }

    private func makeFilterButton(for filter: FavoriteFilter, tag: Int) -> UIButton {
        let button = UIButton(configuration: .plain())
        button.tag = tag
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.addTarget(self, action: #selector(handleFilterTapped(_:)), for: .touchUpInside)
        return button
    }

    @objc
    private func handleFilterTapped(_ sender: UIButton) {
        guard sender.tag >= 0, sender.tag < filters.count else { return }
        let filter = filters[sender.tag]
        guard filter != selectedFilter else { return }
        selectFilter(filter, animated: true, notify: true)
    }

    private func selectFilter(_ filter: FavoriteFilter, animated: Bool, notify: Bool) {
        selectedFilter = filter
        updateButtonStyles()

        if let button = buttons[filter]?.button {
            scrollView.layoutIfNeeded()
            let buttonRect = button.convert(button.bounds, to: scrollView)
            if !scrollView.bounds.inset(by: scrollView.adjustedContentInset).contains(buttonRect) {
                scrollView.scrollRectToVisible(buttonRect.insetBy(dx: -Self.horizontalInset, dy: 0), animated: animated)
            }
        }

        if notify {
            onSelectFilter?(filter)
        }
    }

    private func updateButtonStyles() {
        let selectedFont = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        for filter in filters {
            guard let (button, minimumWidth) = buttons[filter] else { continue }
            let isSelected = filter == selectedFilter
            let count = counts[filter] ?? 0
            let titleText = count > 0 ? "\(filter.displayName) \(count)" : filter.displayName

            var config = UIButton.Configuration.filled()
            config.cornerStyle = .capsule
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)

            if isSelected {
                switch filter {
                case .all:
                    config.baseBackgroundColor = .tintColor
                case .status(let status):
                    config.baseBackgroundColor = status.accentColor
                }
                config.baseForegroundColor = .white
            } else {
                config.baseBackgroundColor = .secondarySystemFill
                config.baseForegroundColor = .label
            }

            // Reserve the selected title's width so changing the font weight cannot shift adjacent buttons.
            let titleWidth = (titleText as NSString).size(withAttributes: [.font: selectedFont]).width
            minimumWidth.constant = ceil(titleWidth) + config.contentInsets.leading + config.contentInsets.trailing

            var attributes = AttributeContainer()
            attributes.font = isSelected ? selectedFont : UIFont.systemFont(ofSize: 13.5)
            config.attributedTitle = AttributedString(titleText, attributes: attributes)

            button.configuration = config
            button.accessibilityTraits = isSelected ? [.button, .selected] : [.button]
        }
    }
}
#endif
