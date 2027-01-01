// BgmSubjectDetail
// Episode grid section view with conditional chapter-type filter chips for the overview tab.

#if canImport(UIKit)
import UIKit

/// Loading and presentation state for `SubjectEpisodeSectionView`.
enum SubjectEpisodeSectionState {
    case loading
    case loaded(episodes: [SubjectEpisode], total: Int, hasMore: Bool, isLoadingMore: Bool)
    case failed(String)
}

/// Overview section displaying episodes from `GET /v0/episodes` as a selectable number grid.
final class SubjectEpisodeSectionView: UIView {
    var onSelectEpisode: ((SubjectEpisode) -> Void)?
    var onRetryTapped: (() -> Void)?
    var onLoadMoreTapped: (() -> Void)?

    private var allEpisodes: [SubjectEpisode] = []
    private var availableRawTypes: [Int] = []
    private var selectedRawType: Int?
    private var typeChipButtons: [(rawType: Int, title: String, button: UIButton)] = []

    private let contentStack: UIStackView = {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private let headerTitleLabel: UILabel = {
        let label = UILabel()
        label.text = "剧集信息"
        label.font = .systemFont(ofSize: 19, weight: .medium)
        label.textColor = .label
        return label
    }()

    private let countLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        label.textColor = .secondaryLabel
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.isHidden = true
        return label
    }()

    private lazy var headerRow: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [headerTitleLabel, countLabel])
        stack.axis = .horizontal
        stack.alignment = .lastBaseline
        stack.spacing = 8
        return stack
    }()

    private let typeFilterScrollView: UIScrollView = {
        let scrollView = UIScrollView()
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.isHidden = true
        return scrollView
    }()

    private let typeFilterStackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private let episodeGridView = SubjectEpisodeGridView()

    private lazy var loadMoreButton: UIButton = {
        var config = UIButton.Configuration.tinted()
        config.cornerStyle = .medium
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
        var titleAttributes = AttributeContainer()
        titleAttributes.font = UIFont.systemFont(ofSize: 14, weight: .medium)
        config.attributedTitle = AttributedString("加载更多", attributes: titleAttributes)

        let button = UIButton(configuration: config)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(handleLoadMoreTapped), for: .touchUpInside)
        return button
    }()

    private lazy var loadMoreContainer: UIView = {
        let container = UIView()
        container.isHidden = true
        container.addSubview(loadMoreButton)
        NSLayoutConstraint.activate([
            loadMoreButton.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            loadMoreButton.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            loadMoreButton.centerXAnchor.constraint(equalTo: container.centerXAnchor),
        ])
        return container
    }()

    private let loadingIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.hidesWhenStopped = true
        indicator.translatesAutoresizingMaskIntoConstraints = false
        return indicator
    }()

    private lazy var loadingContainer: UIView = {
        let container = UIView()
        container.isHidden = true
        container.addSubview(loadingIndicator)
        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 64),
            loadingIndicator.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        return container
    }()

    private let emptyLabel: UILabel = {
        let label = UILabel()
        label.text = "暂无剧集信息"
        label.font = .systemFont(ofSize: 14.5)
        label.textColor = .secondaryLabel
        label.isHidden = true
        return label
    }()

    private let errorLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 14)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    private lazy var retryButton: UIButton = {
        var config = UIButton.Configuration.tinted()
        config.cornerStyle = .medium
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)
        var titleAttributes = AttributeContainer()
        titleAttributes.font = UIFont.systemFont(ofSize: 14, weight: .medium)
        config.attributedTitle = AttributedString("重试", attributes: titleAttributes)

        let button = UIButton(configuration: config)
        button.addTarget(self, action: #selector(handleRetryTapped), for: .touchUpInside)
        return button
    }()

    private lazy var errorStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [errorLabel, retryButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.isHidden = true
        return stack
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
        configure(state: .loading)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) else {
            return
        }
        updateTypeChipAppearances()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        updateTypeChipAppearances()
    }

    func configure(state: SubjectEpisodeSectionState) {
        switch state {
        case .loading:
            loadingContainer.isHidden = false
            loadingIndicator.startAnimating()
            countLabel.isHidden = true
            typeFilterScrollView.isHidden = true
            episodeGridView.isHidden = true
            loadMoreContainer.isHidden = true
            emptyLabel.isHidden = true
            errorStackView.isHidden = true

        case .failed(let message):
            loadingIndicator.stopAnimating()
            loadingContainer.isHidden = true
            countLabel.isHidden = true
            typeFilterScrollView.isHidden = true
            episodeGridView.isHidden = true
            loadMoreContainer.isHidden = true
            emptyLabel.isHidden = true
            errorLabel.text = message
            errorStackView.isHidden = false

        case .loaded(let episodes, let total, let hasMore, let isLoadingMore):
            loadingIndicator.stopAnimating()
            loadingContainer.isHidden = true
            errorStackView.isHidden = true
            allEpisodes = episodes

            guard !episodes.isEmpty else {
                countLabel.isHidden = true
                typeFilterScrollView.isHidden = true
                episodeGridView.isHidden = true
                loadMoreContainer.isHidden = true
                emptyLabel.isHidden = false
                return
            }

            emptyLabel.isHidden = true
            countLabel.isHidden = false
            if hasMore, total > episodes.count {
                countLabel.text = "已加载 \(episodes.count) / \(total)"
            } else {
                countLabel.text = "共 \(max(total, episodes.count)) 集"
            }

            rebuildTypeFilters()
            renderFilteredEpisodes()

            loadMoreContainer.isHidden = !hasMore
            if hasMore {
                updateLoadMoreButton(isLoading: isLoadingMore)
            }
        }
    }

    // MARK: - Setup

    private func setupViews() {
        typeFilterStackView.setContentHuggingPriority(.required, for: .vertical)
        typeFilterStackView.setContentCompressionResistancePriority(.required, for: .vertical)
        typeFilterScrollView.addSubview(typeFilterStackView)
        NSLayoutConstraint.activate([
            typeFilterStackView.topAnchor.constraint(equalTo: typeFilterScrollView.contentLayoutGuide.topAnchor),
            typeFilterStackView.leadingAnchor.constraint(equalTo: typeFilterScrollView.contentLayoutGuide.leadingAnchor),
            typeFilterStackView.trailingAnchor.constraint(equalTo: typeFilterScrollView.contentLayoutGuide.trailingAnchor),
            typeFilterStackView.bottomAnchor.constraint(equalTo: typeFilterScrollView.contentLayoutGuide.bottomAnchor),
            typeFilterScrollView.frameLayoutGuide.heightAnchor.constraint(equalTo: typeFilterStackView.heightAnchor),
        ])

        episodeGridView.onSelectEpisode = { [weak self] episode in
            self?.onSelectEpisode?(episode)
        }

        contentStack.addArrangedSubview(headerRow)
        contentStack.addArrangedSubview(typeFilterScrollView)
        contentStack.addArrangedSubview(episodeGridView)
        contentStack.addArrangedSubview(loadMoreContainer)
        contentStack.addArrangedSubview(loadingContainer)
        contentStack.addArrangedSubview(emptyLabel)
        contentStack.addArrangedSubview(errorStackView)

        addSubview(contentStack)
        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: topAnchor),
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    // MARK: - Filtering

    private func rebuildTypeFilters() {
        var countsByType: [Int: Int] = [:]
        for episode in allEpisodes {
            countsByType[episode.type, default: 0] += 1
        }

        let orderedKnownTypes = SubjectEpisodeType.allCases
            .map(\.rawValue)
            .filter { countsByType[$0] != nil }
        let knownSet = Set(orderedKnownTypes)
        let unknownTypes = countsByType.keys.filter { !knownSet.contains($0) }.sorted()
        availableRawTypes = orderedKnownTypes + unknownTypes

        if let current = selectedRawType, availableRawTypes.contains(current) {
            selectedRawType = current
        } else if availableRawTypes.contains(SubjectEpisodeType.mainStory.rawValue) {
            selectedRawType = SubjectEpisodeType.mainStory.rawValue
        } else {
            selectedRawType = availableRawTypes.first
        }

        typeChipButtons.forEach { $0.button.removeFromSuperview() }
        typeChipButtons.removeAll()

        let shouldShowFilter = availableRawTypes.count > 1
        typeFilterScrollView.isHidden = !shouldShowFilter
        guard shouldShowFilter else { return }

        for rawType in availableRawTypes {
            let count = countsByType[rawType] ?? 0
            let title = "\(Self.typeDisplayTitle(for: rawType)) \(count)"
            let button = makeTypeChipButton(title: title, rawType: rawType)
            typeFilterStackView.addArrangedSubview(button)
            typeChipButtons.append((rawType: rawType, title: title, button: button))
        }
        updateTypeChipAppearances()
    }

    private func makeTypeChipButton(title: String, rawType: Int) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        config.background.cornerRadius = 8

        let button = UIButton(configuration: config)
        button.tag = rawType
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .vertical)
        button.setContentCompressionResistancePriority(.required, for: .vertical)
        button.addTarget(self, action: #selector(handleTypeChipTapped(_:)), for: .touchUpInside)
        return button
    }

    private func updateTypeChipAppearances() {
        let separatorColor = UIColor.separator.resolvedColor(with: traitCollection)
        let tint = tintColor ?? UIColor.tintColor

        for item in typeChipButtons {
            let isSelected = item.rawType == selectedRawType
            var config = item.button.configuration ?? .plain()
            var titleAttributes = AttributeContainer()
            titleAttributes.font = UIFont.systemFont(
                ofSize: 13.5,
                weight: isSelected ? .semibold : .regular
            )
            config.attributedTitle = AttributedString(item.title, attributes: titleAttributes)
            config.baseForegroundColor = isSelected ? tint : .secondaryLabel
            config.background.backgroundColor = isSelected ? tint.withAlphaComponent(0.14) : .clear
            config.background.strokeColor = isSelected ? tint.withAlphaComponent(0.35) : separatorColor
            config.background.strokeWidth = 1
            item.button.configuration = config
            item.button.accessibilityTraits = isSelected ? [.button, .selected] : [.button]
        }
    }

    private func renderFilteredEpisodes() {
        let filtered: [SubjectEpisode]
        if availableRawTypes.count > 1, let selectedRawType {
            filtered = allEpisodes.filter { $0.type == selectedRawType }
        } else {
            filtered = allEpisodes
        }
        episodeGridView.configure(with: filtered)
        episodeGridView.isHidden = filtered.isEmpty
    }

    private func updateLoadMoreButton(isLoading: Bool) {
        guard var config = loadMoreButton.configuration else { return }
        config.showsActivityIndicator = isLoading
        var titleAttributes = AttributeContainer()
        titleAttributes.font = UIFont.systemFont(ofSize: 14, weight: .medium)
        config.attributedTitle = AttributedString(isLoading ? "加载中…" : "加载更多", attributes: titleAttributes)
        loadMoreButton.configuration = config
        loadMoreButton.isEnabled = !isLoading
    }

    private static func typeDisplayTitle(for rawType: Int) -> String {
        SubjectEpisodeType(rawValue: rawType)?.shortTitle ?? "其他"
    }

    // MARK: - Actions

    @objc
    private func handleTypeChipTapped(_ sender: UIButton) {
        let tappedRawType = sender.tag
        guard tappedRawType != selectedRawType else { return }
        selectedRawType = tappedRawType
        updateTypeChipAppearances()
        renderFilteredEpisodes()
    }

    @objc
    private func handleRetryTapped() {
        onRetryTapped?()
    }

    @objc
    private func handleLoadMoreTapped() {
        onLoadMoreTapped?()
    }
}

/// Self-sizing wrapping grid of square-like episode number buttons.
private final class SubjectEpisodeGridView: UIView {
    private static let horizontalSpacing: CGFloat = 6
    private static let verticalSpacing: CGFloat = 6
    private static let minCellWidth: CGFloat = 42
    private static let cellHeight: CGFloat = 34
    private static let minColumns = 5

    var onSelectEpisode: ((SubjectEpisode) -> Void)?

    private var episodes: [SubjectEpisode] = []
    private var cellButtons: [EpisodeGridButton] = []
    private var cachedWidth: CGFloat = 0
    private var cachedHeight: CGFloat = 0

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: cachedHeight)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with episodes: [SubjectEpisode]) {
        self.episodes = episodes
        cellButtons.forEach { $0.removeFromSuperview() }
        cellButtons.removeAll()

        for (index, episode) in episodes.enumerated() {
            let button = EpisodeGridButton(episode: episode)
            button.tag = index
            button.addTarget(self, action: #selector(handleCellTapped(_:)), for: .touchUpInside)
            addSubview(button)
            cellButtons.append(button)
        }

        cachedWidth = 0
        updateLayout(forWidth: bounds.width)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateLayout(forWidth: bounds.width)
    }

    private func updateLayout(forWidth width: CGFloat) {
        guard width > 0 else {
            if cachedHeight != 0 {
                cachedHeight = 0
                invalidateIntrinsicContentSize()
            }
            return
        }

        if abs(width - cachedWidth) < 0.5 {
            return
        }

        guard !cellButtons.isEmpty else {
            cachedWidth = width
            if cachedHeight != 0 {
                cachedHeight = 0
                invalidateIntrinsicContentSize()
            }
            return
        }

        let columns = max(
            Self.minColumns,
            Int(floor((width + Self.horizontalSpacing) / (Self.minCellWidth + Self.horizontalSpacing)))
        )
        let totalHorizontalSpacing = CGFloat(columns - 1) * Self.horizontalSpacing
        let cellWidth = (width - totalHorizontalSpacing) / CGFloat(columns)

        for (index, button) in cellButtons.enumerated() {
            let row = index / columns
            let column = index % columns
            let originX = CGFloat(column) * (cellWidth + Self.horizontalSpacing)
            let originY = CGFloat(row) * (Self.cellHeight + Self.verticalSpacing)
            button.frame = CGRect(x: originX, y: originY, width: cellWidth, height: Self.cellHeight)
        }

        let rowCount = (cellButtons.count + columns - 1) / columns
        let totalHeight = ceil(
            CGFloat(rowCount) * Self.cellHeight + CGFloat(max(rowCount - 1, 0)) * Self.verticalSpacing
        )
        cachedWidth = width
        if abs(cachedHeight - totalHeight) > 0.5 {
            cachedHeight = totalHeight
            invalidateIntrinsicContentSize()
        }
    }

    @objc
    private func handleCellTapped(_ sender: UIControl) {
        let index = sender.tag
        guard episodes.indices.contains(index) else { return }
        onSelectEpisode?(episodes[index])
    }
}

/// Compact rounded grid button representing a single episode number.
private final class EpisodeGridButton: UIControl {
    private let airStatus: SubjectEpisodeAirStatus

    private let numberLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.72
        label.lineBreakMode = .byClipping
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    override var isHighlighted: Bool {
        didSet {
            updateColors()
        }
    }

    init(episode: SubjectEpisode) {
        self.airStatus = episode.airStatus()
        super.init(frame: .zero)

        layer.cornerRadius = 8
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        clipsToBounds = true

        let numberText = episode.displayNumber
        numberLabel.text = numberText.isEmpty ? "-" : numberText
        addSubview(numberLabel)
        NSLayoutConstraint.activate([
            numberLabel.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            numberLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            numberLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            numberLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])

        isAccessibilityElement = true
        accessibilityTraits = .button
        let title = episode.displayTitle
        let statusText: String
        switch airStatus {
        case .aired: statusText = "已放送"
        case .airingToday: statusText = "今日放送"
        case .upcoming: statusText = "尚未放送"
        }
        accessibilityLabel = title.isEmpty
            ? "\(episode.episodeLabel)，\(statusText)"
            : "\(episode.episodeLabel)，\(title)，\(statusText)"
        accessibilityHint = "点击查看该集详情"

        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) else {
            return
        }
        updateColors()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        updateColors()
    }

    private func updateColors() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        let normalTintAlpha: CGFloat = isDark ? 0.24 : 0.16
        let highlightedTintAlpha: CGFloat = isDark ? 0.36 : 0.28
        let borderTintAlpha: CGFloat = isDark ? 0.45 : 0.35

        switch airStatus {
        case .aired:
            let accent = (tintColor ?? UIColor.tintColor).resolvedColor(with: traitCollection)
            backgroundColor = accent.withAlphaComponent(isHighlighted ? highlightedTintAlpha : normalTintAlpha)
            layer.borderColor = accent.withAlphaComponent(borderTintAlpha).cgColor
            numberLabel.textColor = accent

        case .airingToday:
            let green = UIColor.systemGreen.resolvedColor(with: traitCollection)
            backgroundColor = green.withAlphaComponent(isHighlighted ? highlightedTintAlpha : normalTintAlpha)
            layer.borderColor = green.withAlphaComponent(borderTintAlpha).cgColor
            numberLabel.textColor = .systemGreen

        case .upcoming:
            backgroundColor = isHighlighted ? .systemFill : .secondarySystemFill
            layer.borderColor = UIColor.separator.resolvedColor(with: traitCollection).cgColor
            numberLabel.textColor = .secondaryLabel
        }
    }
}
#endif
