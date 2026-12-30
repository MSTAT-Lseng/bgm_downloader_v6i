// BgmDownload
// Horizontal scrollable pill bar filtering download tasks by status category.

#if canImport(UIKit)
import UIKit

/// Scrollable row of pill buttons for selecting a `DownloadFilter`.
final class DownloadStatusFilterBarView: UIView {
    private static let barHeight: CGFloat = 48
    private static let horizontalInset: CGFloat = 16
    private static let chipSpacing: CGFloat = 8

    var onSelectFilter: ((DownloadFilter) -> Void)?

    private(set) var selectedFilter: DownloadFilter = .all

    private let scrollView: UIScrollView = {
        let view = UIScrollView()
        view.showsHorizontalScrollIndicator = false
        view.showsVerticalScrollIndicator = false
        view.alwaysBounceHorizontal = true
        view.contentInset = UIEdgeInsets(
            top: 0,
            left: DownloadStatusFilterBarView.horizontalInset,
            bottom: 0,
            right: DownloadStatusFilterBarView.horizontalInset
        )
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let stackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = DownloadStatusFilterBarView.chipSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private let separatorView: UIView = {
        let view = UIView()
        view.backgroundColor = .separator
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let filters = DownloadFilter.allFilters
    private var buttons: [DownloadFilter: UIButton] = [:]
    private var counts: [DownloadFilter: Int] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
        updateButtonStyles()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateCounts(_ counts: [DownloadFilter: Int]) {
        self.counts = counts
        updateButtonStyles()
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
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stackView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),

            separatorView.leadingAnchor.constraint(equalTo: leadingAnchor),
            separatorView.trailingAnchor.constraint(equalTo: trailingAnchor),
            separatorView.bottomAnchor.constraint(equalTo: bottomAnchor),
            separatorView.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale),
        ])

        for (index, filter) in filters.enumerated() {
            let button = UIButton(configuration: .plain())
            button.tag = index
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.addTarget(self, action: #selector(handleFilterTapped(_:)), for: .touchUpInside)
            buttons[filter] = button
            stackView.addArrangedSubview(button)
        }
    }

    @objc private func handleFilterTapped(_ sender: UIButton) {
        guard filters.indices.contains(sender.tag) else { return }
        let filter = filters[sender.tag]
        guard filter != selectedFilter else { return }
        selectedFilter = filter
        updateButtonStyles()

        if let button = buttons[filter] {
            scrollView.scrollRectToVisible(button.frame.insetBy(dx: -16, dy: 0), animated: true)
        }
        onSelectFilter?(filter)
    }

    private func updateButtonStyles() {
        for filter in filters {
            guard let button = buttons[filter] else { continue }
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
                case .category(.downloading):
                    config.baseBackgroundColor = .systemBlue
                case .category(.queued):
                    config.baseBackgroundColor = .systemOrange
                case .category(.finished):
                    config.baseBackgroundColor = .systemGreen
                }
                config.baseForegroundColor = .white
            } else {
                config.baseBackgroundColor = .secondarySystemFill
                config.baseForegroundColor = .label
            }

            var attributes = AttributeContainer()
            attributes.font = UIFont.systemFont(ofSize: 13.5, weight: isSelected ? .semibold : .regular)
            config.attributedTitle = AttributedString(titleText, attributes: attributes)

            button.configuration = config
            button.accessibilityTraits = isSelected ? [.button, .selected] : [.button]
        }
    }
}
#endif
