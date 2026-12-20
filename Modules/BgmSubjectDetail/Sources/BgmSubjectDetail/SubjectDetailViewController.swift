// BgmSubjectDetail
// Detail view controller presenting a subject's cover, title, metadata, inline action buttons,
// tab bar, expandable summary, and tag chips.

#if canImport(UIKit)
import UIKit

/// Optional initial preview data rendered while full details are fetched from the API.
public struct SubjectDetailPreview: Equatable, Sendable {
    public let title: String?
    public let coverURL: URL?
    public let airDate: String?
    public let ratingScore: Double?
    public let ratingTotal: Int?

    public init(
        title: String? = nil,
        coverURL: URL? = nil,
        airDate: String? = nil,
        ratingScore: Double? = nil,
        ratingTotal: Int? = nil
    ) {
        self.title = title
        self.coverURL = coverURL
        self.airDate = airDate
        self.ratingScore = ratingScore
        self.ratingTotal = ratingTotal
    }
}

/// Visual accent style for the favorite button when a subject is favorited.
public enum SubjectFavoriteAccent: Equatable, Sendable {
    case tint
    case pink
    case blue
    case green
    case orange
    case gray

    var uiColor: UIColor {
        switch self {
        case .tint: return .tintColor
        case .pink: return .systemPink
        case .blue: return .systemBlue
        case .green: return .systemGreen
        case .orange: return .systemOrange
        case .gray: return .systemGray
        }
    }
}

/// Display state for the favorite action button on the subject detail screen.
public struct SubjectFavoriteButtonState: Equatable, Sendable {
    public let title: String
    public let isFavorited: Bool
    public let symbolName: String?
    public let accent: SubjectFavoriteAccent

    public init(
        title: String,
        isFavorited: Bool,
        symbolName: String? = nil,
        accent: SubjectFavoriteAccent = .tint
    ) {
        self.title = title
        self.isFavorited = isFavorited
        self.symbolName = symbolName
        self.accent = accent
    }

    public static let notFavorited = SubjectFavoriteButtonState(
        title: "收藏番剧",
        isFavorited: false,
        symbolName: "heart",
        accent: .tint
    )
}

/// Entry view controller displaying full Bangumi subject details.
public final class SubjectDetailViewController: UIViewController {
    private static let horizontalInset: CGFloat = 16
    private static let coverAspectRatio: CGFloat = 1.4
    private static let coverWidthRatio: CGFloat = 0.31
    private static let coverMinWidth: CGFloat = 96
    private static let coverMaxWidth: CGFloat = 160
    private static let coverCornerRadius: CGFloat = 12
    private static let coverRevealDuration: TimeInterval = 0.22
    private static let collapsedSummaryLineLimit = 6
    private static let summaryFont = UIFont.systemFont(ofSize: 15, weight: .regular)
    private static let summaryLineSpacing: CGFloat = 5
    private static let summaryFadeOutDuration: TimeInterval = 0.12
    private static let summaryFadeInDuration: TimeInterval = 0.16
    private static let actionButtonHeight: CGFloat = 44
    private static let watchToFavoriteWidthRatio: CGFloat = 1.35
    private static let bottomContentPadding: CGFloat = 24
    private static let episodesPageSize = 200

    private static let coverPlaceholderIcon: UIImage? = {
        let config = UIImage.SymbolConfiguration(pointSize: 32, weight: .regular)
        return UIImage(systemName: "photo", withConfiguration: config)
    }()

    /// Optional externally-provided comments (吐槽) panel displayed in the 吐槽 tab.
    /// The host app injects a `BgmComments.CommentsSectionView` to avoid a module dependency.
    public var commentsView: UIView? {
        didSet {
            guard oldValue !== commentsView else { return }
            oldValue?.removeFromSuperview()
            commentsInstalled = false
            if commentsView != nil {
                installCommentsViewIfNeeded()
            }
            commentsContainerView.isHidden = true
            updateVisibleTabContent(for: tabBarView.selectedTab)
        }
    }

    /// Called when the visible comments panel's host scrolls or finishes layout.
    public var onCommentsViewportChanged: ((UIScrollView) -> Void)?

    private let subjectID: Int
    private let preview: SubjectDetailPreview?
    private let client: SubjectDetailClient
    private let imageLoader: SubjectCoverImageLoader
    private let favoriteStateProvider: (@Sendable () async -> SubjectFavoriteButtonState)?
    private let onFavoriteTapped: ((SubjectDetail?) -> Void)?
    private let onWatchTapped: ((SubjectDetail?) -> Void)?
    private let onMoreTapped: ((SubjectDetail?) -> Void)?

    private enum LoadState {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    private var subject: SubjectDetail?
    private var loadState: LoadState = .idle
    private var favoriteState: SubjectFavoriteButtonState
    private var currentTitle: String?
    private var currentCoverURL: URL?
    private var normalizedSummary = ""
    private var isSummaryExpanded = false
    private var summaryTransitionToken = UUID()
    private var lastSummaryMeasuredWidth: CGFloat = 0
    private var loadTask: Task<Void, Never>?
    private var episodesTask: Task<Void, Never>?
    private var coverImageTask: Task<Void, Never>?
    private var favoriteStateTask: Task<Void, Never>?
    private var episodes: [SubjectEpisode] = []
    private var episodesTotal = 0
    private var episodesNextOffset = 0
    private var hasMoreEpisodes = false
    private var isLoadingMoreEpisodes = false

    private var headerTopConstraint: NSLayoutConstraint?
    private var backdropTopConstraint: NSLayoutConstraint?
    private var contentBottomConstraint: NSLayoutConstraint?
    private var tabContentTopConstraint: NSLayoutConstraint?
    private var isCommentsViewportCheckScheduled = false

    // MARK: - Scroll & Backdrop

    private lazy var scrollView: UIScrollView = {
        let view = UIScrollView()
        view.backgroundColor = .clear
        view.contentInsetAdjustmentBehavior = .never
        view.alwaysBounceVertical = true
        view.delegate = self
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let contentView: UIView = {
        let view = UIView()
        view.backgroundColor = .clear
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let backdropContainerView: UIView = {
        let view = UIView()
        view.clipsToBounds = true
        view.isUserInteractionEnabled = false
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let backdropImageView: UIImageView = {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.alpha = 0
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    private let backdropBlurView: UIVisualEffectView = {
        let view = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let backdropGradientView: GradientFadeView = {
        let view = GradientFadeView()
        view.isUserInteractionEnabled = false
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    // MARK: - Hero Header

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 19, weight: .semibold)
        label.textColor = .label
        label.numberOfLines = 2
        label.lineBreakMode = .byTruncatingTail
        return label
    }()

    private let heroRowView: UIView = {
        let view = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let coverContainerView: UIView = {
        let view = UIView()
        view.backgroundColor = .tertiarySystemFill
        view.layer.cornerRadius = SubjectDetailViewController.coverCornerRadius
        view.layer.cornerCurve = .continuous
        view.clipsToBounds = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let coverPlaceholderImageView: UIImageView = {
        let imageView = UIImageView(image: SubjectDetailViewController.coverPlaceholderIcon)
        imageView.tintColor = .tertiaryLabel
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    private let coverImageView: UIImageView = {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.alpha = 0
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    private let airDateCaptionLabel = SubjectDetailViewController.makeMetadataCaptionLabel(text: "放送开始:")
    private let airDateValueLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 17, weight: .semibold)
        label.textColor = .tintColor
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.78
        return label
    }()

    private let ratingCaptionLabel = SubjectDetailViewController.makeMetadataCaptionLabel(text: "评分:")
    private let ratingValueLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 17, weight: .semibold)
        label.textColor = .tintColor
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }()
    private let ratingStarsView = SubjectRatingStarsView()

    private lazy var watchButton: UIButton = {
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .large
        config.image = UIImage(
            systemName: "play.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )
        config.imagePadding = 8
        config.titleLineBreakMode = .byTruncatingTail
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        var titleAttributes = AttributeContainer()
        titleAttributes.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        config.attributedTitle = AttributedString("开始观看", attributes: titleAttributes)

        let button = UIButton(configuration: config)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(handleWatchTapped), for: .touchUpInside)
        return button
    }()

    private lazy var favoriteButton: UIButton = {
        var config = UIButton.Configuration.tinted()
        config.cornerStyle = .large
        config.image = UIImage(
            systemName: "heart",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        )
        config.imagePadding = 6
        config.titleLineBreakMode = .byTruncatingTail
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
        var titleAttributes = AttributeContainer()
        titleAttributes.font = UIFont.systemFont(ofSize: 15, weight: .medium)
        config.attributedTitle = AttributedString("收藏番剧", attributes: titleAttributes)

        let button = UIButton(configuration: config)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(handleFavoriteTapped), for: .touchUpInside)
        return button
    }()

    private lazy var actionButtonsStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [watchButton, favoriteButton])
        stack.axis = .horizontal
        stack.alignment = .fill
        stack.distribution = .fill
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    // MARK: - Tabs & Content

    private let tabBarView: SubjectTabBarView = {
        let view = SubjectTabBarView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let tabContentStackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private let summaryHeaderLabel = SubjectDetailViewController.makeSectionHeaderLabel(text: "简介")
    private let summaryLabel: UILabel = {
        let label = UILabel()
        label.font = SubjectDetailViewController.summaryFont
        label.textColor = .label
        label.numberOfLines = SubjectDetailViewController.collapsedSummaryLineLimit
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private lazy var expandSummaryButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = .tintColor
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 4, trailing: 0)
        var titleAttributes = AttributeContainer()
        titleAttributes.font = UIFont.systemFont(ofSize: 14, weight: .medium)
        config.attributedTitle = AttributedString("加载更多", attributes: titleAttributes)

        let button = UIButton(configuration: config)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(handleToggleSummaryTapped), for: .touchUpInside)
        return button
    }()

    private lazy var expandSummaryRow: UIView = {
        let container = UIView()
        container.isHidden = true
        container.addSubview(expandSummaryButton)
        NSLayoutConstraint.activate([
            expandSummaryButton.topAnchor.constraint(equalTo: container.topAnchor),
            expandSummaryButton.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            expandSummaryButton.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            expandSummaryButton.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor),
        ])
        return container
    }()

    private let tagsHeaderLabel = SubjectDetailViewController.makeSectionHeaderLabel(text: "标签")
    private let tagFlowView = SubjectTagFlowView()
    private let emptyTagsLabel: UILabel = {
        let label = UILabel()
        label.text = "暂无标签"
        label.font = .systemFont(ofSize: 14.5)
        label.textColor = .secondaryLabel
        label.isHidden = true
        return label
    }()

    private lazy var tagsStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [tagsHeaderLabel, tagFlowView, emptyTagsLabel])
        stack.axis = .vertical
        stack.spacing = 12
        return stack
    }()

    private let episodeSectionView = SubjectEpisodeSectionView()
    private let wikiInfoView = SubjectWikiInfoView()
    private let ratingDistributionView = SubjectRatingDistributionView()
    private let collectionStatsView = SubjectCollectionStatsView()

    private lazy var overviewStackView: UIStackView = {
        let summaryStack = UIStackView(arrangedSubviews: [summaryHeaderLabel, summaryLabel, expandSummaryRow])
        summaryStack.axis = .vertical
        summaryStack.spacing = 10
        summaryStack.setCustomSpacing(4, after: summaryLabel)

        let stack = UIStackView(arrangedSubviews: [summaryStack, episodeSectionView])
        stack.axis = .vertical
        stack.spacing = 24
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private lazy var wikiStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [wikiInfoView])
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private lazy var statisticsStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [ratingDistributionView, collectionStatsView, tagsStackView])
        stack.axis = .vertical
        stack.spacing = 24
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private let placeholderIconView: UIImageView = {
        let imageView = UIImageView()
        imageView.tintColor = .tertiaryLabel
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    private let placeholderMessageLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 15)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    private lazy var placeholderTabView: UIView = {
        let container = UIView()
        container.isHidden = true
        container.translatesAutoresizingMaskIntoConstraints = false

        let stack = UIStackView(arrangedSubviews: [placeholderIconView, placeholderMessageLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: 220),
            placeholderIconView.widthAnchor.constraint(equalToConstant: 28),
            placeholderIconView.heightAnchor.constraint(equalToConstant: 28),
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -24),
        ])
        return container
    }()

    /// Host container for an externally-injected comments panel. A stack view is
    /// used so the panel's self-sizing intrinsic height propagates to the host.
    private lazy var commentsContainerView: UIStackView = {
        let container = UIStackView()
        container.axis = .vertical
        container.backgroundColor = .clear
        container.isHidden = true
        container.translatesAutoresizingMaskIntoConstraints = false
        return container
    }()

    private var commentsInstalled = false

    /// Installs the injected comments panel once. The panel sizes itself to its
    /// content and, as an arranged subview of this stack, grows the host layout.
    private func installCommentsViewIfNeeded() {
        guard !commentsInstalled, let commentsView else { return }
        commentsContainerView.addArrangedSubview(commentsView)
        commentsInstalled = true
    }

    // MARK: - Inline Loading / Error (when preview header is visible)

    private let inlineActivityIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.hidesWhenStopped = true
        indicator.translatesAutoresizingMaskIntoConstraints = false
        return indicator
    }()

    private let inlineErrorLabel = SubjectDetailViewController.makeErrorLabel()
    private lazy var inlineRetryButton = makeRetryButton()
    private lazy var inlineErrorStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [inlineErrorLabel, inlineRetryButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.isHidden = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private lazy var inlineStateContainer: UIView = {
        let container = UIView()
        container.isHidden = true
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(inlineActivityIndicator)
        container.addSubview(inlineErrorStackView)

        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
            inlineActivityIndicator.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            inlineActivityIndicator.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            inlineErrorStackView.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            inlineErrorStackView.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            inlineErrorStackView.leadingAnchor.constraint(
                greaterThanOrEqualTo: container.leadingAnchor,
                constant: 16
            ),
            inlineErrorStackView.trailingAnchor.constraint(
                lessThanOrEqualTo: container.trailingAnchor,
                constant: -16
            ),
        ])
        return container
    }()

    // MARK: - Full-Screen Loading / Error (when no preview is supplied)

    private let fullScreenActivityIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.hidesWhenStopped = true
        indicator.translatesAutoresizingMaskIntoConstraints = false
        return indicator
    }()

    private let fullScreenErrorLabel = SubjectDetailViewController.makeErrorLabel()
    private lazy var fullScreenRetryButton = makeRetryButton()
    private lazy var fullScreenErrorStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [fullScreenErrorLabel, fullScreenRetryButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.isHidden = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    // MARK: - Lifecycle

    public init(
        subjectID: Int,
        preview: SubjectDetailPreview? = nil,
        client: SubjectDetailClient = SubjectDetailClient(),
        initialFavoriteState: SubjectFavoriteButtonState = .notFavorited,
        favoriteStateProvider: (@Sendable () async -> SubjectFavoriteButtonState)? = nil,
        onFavoriteTapped: ((SubjectDetail?) -> Void)? = nil,
        onWatchTapped: ((SubjectDetail?) -> Void)? = nil,
        onMoreTapped: ((SubjectDetail?) -> Void)? = nil
    ) {
        self.subjectID = subjectID
        self.preview = preview
        self.client = client
        self.imageLoader = .shared
        self.favoriteState = initialFavoriteState
        self.favoriteStateProvider = favoriteStateProvider
        self.onFavoriteTapped = onFavoriteTapped
        self.onWatchTapped = onWatchTapped
        self.onMoreTapped = onMoreTapped
        super.init(nibName: nil, bundle: nil)
        self.hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        loadTask?.cancel()
        episodesTask?.cancel()
        coverImageTask?.cancel()
        favoriteStateTask?.cancel()
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        configureNavigationBar()
        setupViews()
        applyFavoriteState(favoriteState)
        applyInitialPreviewIfAvailable()
        loadSubjectDetail()
        loadEpisodes(reset: true)
        refreshFavoriteState()
        BgmSubjectDetail.logger.v("SubjectDetailViewController loaded for subject \(subjectID)")
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshFavoriteState()
    }

    /// Updates the displayed favorite status on the favorite action button.
    public func updateFavoriteState(_ state: SubjectFavoriteButtonState) {
        favoriteState = state
        guard isViewLoaded else { return }
        applyFavoriteState(state)
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateSafeAreaDependentSpacing()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateSummaryExpansionControlIfNeeded()
        notifyCommentsViewportChanged()
    }

    // MARK: - Setup

    private func configureNavigationBar() {
        let transparentAppearance = UINavigationBarAppearance()
        transparentAppearance.configureWithTransparentBackground()

        let standardAppearance = UINavigationBarAppearance()
        standardAppearance.configureWithDefaultBackground()

        navigationItem.scrollEdgeAppearance = transparentAppearance
        navigationItem.standardAppearance = standardAppearance
        navigationItem.compactAppearance = standardAppearance
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.title = nil

        let moreMenu = UIMenu(children: [
            UIAction(title: "在 Bangumi 查看", image: UIImage(systemName: "safari")) { [weak self] _ in
                self?.openSubjectPageInBrowser()
            }
        ])
        let moreItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: moreMenu)
        moreItem.accessibilityLabel = "更多"
        navigationItem.rightBarButtonItem = moreItem
    }

    private func setupViews() {
        view.addSubview(scrollView)
        view.addSubview(fullScreenActivityIndicator)
        view.addSubview(fullScreenErrorStackView)

        scrollView.addSubview(contentView)

        backdropContainerView.addSubview(backdropImageView)
        backdropContainerView.addSubview(backdropBlurView)
        backdropContainerView.addSubview(backdropGradientView)

        contentView.addSubview(backdropContainerView)
        contentView.addSubview(heroRowView)
        contentView.addSubview(actionButtonsStackView)
        contentView.addSubview(tabBarView)
        contentView.addSubview(tabContentStackView)

        coverContainerView.addSubview(coverPlaceholderImageView)
        coverContainerView.addSubview(coverImageView)
        heroRowView.addSubview(coverContainerView)

        let ratingRowStack = UIStackView(arrangedSubviews: [ratingValueLabel, ratingStarsView])
        ratingRowStack.axis = .horizontal
        ratingRowStack.alignment = .center
        ratingRowStack.spacing = 8

        let airDateStack = makeStatBlock(caption: airDateCaptionLabel, valueView: airDateValueLabel, spacing: 2)
        let ratingStack = makeStatBlock(caption: ratingCaptionLabel, valueView: ratingRowStack, spacing: 3)

        let infoStackView = UIStackView(arrangedSubviews: [titleLabel, airDateStack, ratingStack])
        infoStackView.axis = .vertical
        infoStackView.alignment = .leading
        infoStackView.spacing = 10
        infoStackView.setCustomSpacing(10, after: titleLabel)
        infoStackView.translatesAutoresizingMaskIntoConstraints = false

        heroRowView.addSubview(infoStackView)

        tabContentStackView.addArrangedSubview(overviewStackView)
        tabContentStackView.addArrangedSubview(wikiStackView)
        tabContentStackView.addArrangedSubview(statisticsStackView)
        tabContentStackView.addArrangedSubview(placeholderTabView)
        tabContentStackView.addArrangedSubview(commentsContainerView)
        tabContentStackView.addArrangedSubview(inlineStateContainer)

        tabBarView.onSelectTab = { [weak self] tab in
            self?.updateVisibleTabContent(for: tab)
        }

        episodeSectionView.onSelectEpisode = { [weak self] episode in
            self?.presentEpisodeDetail(episode)
        }
        episodeSectionView.onRetryTapped = { [weak self] in
            self?.loadEpisodes(reset: true)
        }
        episodeSectionView.onLoadMoreTapped = { [weak self] in
            self?.loadEpisodes(reset: false)
        }

        let headerTop = heroRowView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12)
        headerTopConstraint = headerTop

        let backdropTop = backdropContainerView.topAnchor.constraint(equalTo: contentView.topAnchor)
        backdropTopConstraint = backdropTop

        let contentBottom = tabContentStackView.bottomAnchor.constraint(
            equalTo: contentView.bottomAnchor,
            constant: -Self.bottomContentPadding
        )
        contentBottomConstraint = contentBottom

        let tabContentTop = tabContentStackView.topAnchor.constraint(
            equalTo: tabBarView.bottomAnchor,
            constant: tabBarView.selectedTab == .comments ? 6 : 18
        )
        tabContentTopConstraint = tabContentTop

        let coverProportionalWidth = coverContainerView.widthAnchor.constraint(
            equalTo: heroRowView.widthAnchor,
            multiplier: Self.coverWidthRatio
        )
        coverProportionalWidth.priority = .defaultHigh

        let coverTopEqualsRow = coverContainerView.topAnchor.constraint(
            equalTo: heroRowView.topAnchor
        )
        coverTopEqualsRow.priority = .defaultHigh

        let coverBottomEqualsRow = coverContainerView.bottomAnchor.constraint(
            equalTo: heroRowView.bottomAnchor
        )
        coverBottomEqualsRow.priority = .defaultHigh

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            contentView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            contentView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),

            backdropTop,
            backdropContainerView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            backdropContainerView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            backdropContainerView.bottomAnchor.constraint(equalTo: tabBarView.topAnchor, constant: 16),

            backdropImageView.topAnchor.constraint(equalTo: backdropContainerView.topAnchor),
            backdropImageView.leadingAnchor.constraint(equalTo: backdropContainerView.leadingAnchor),
            backdropImageView.trailingAnchor.constraint(equalTo: backdropContainerView.trailingAnchor),
            backdropImageView.bottomAnchor.constraint(equalTo: backdropContainerView.bottomAnchor),

            backdropBlurView.topAnchor.constraint(equalTo: backdropContainerView.topAnchor),
            backdropBlurView.leadingAnchor.constraint(equalTo: backdropContainerView.leadingAnchor),
            backdropBlurView.trailingAnchor.constraint(equalTo: backdropContainerView.trailingAnchor),
            backdropBlurView.bottomAnchor.constraint(equalTo: backdropContainerView.bottomAnchor),

            backdropGradientView.topAnchor.constraint(equalTo: backdropContainerView.topAnchor),
            backdropGradientView.leadingAnchor.constraint(equalTo: backdropContainerView.leadingAnchor),
            backdropGradientView.trailingAnchor.constraint(equalTo: backdropContainerView.trailingAnchor),
            backdropGradientView.bottomAnchor.constraint(equalTo: backdropContainerView.bottomAnchor),

            headerTop,
            heroRowView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.horizontalInset),
            heroRowView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Self.horizontalInset),

            coverContainerView.topAnchor.constraint(greaterThanOrEqualTo: heroRowView.topAnchor),
            coverTopEqualsRow,
            coverContainerView.centerYAnchor.constraint(equalTo: heroRowView.centerYAnchor),
            coverContainerView.leadingAnchor.constraint(equalTo: heroRowView.leadingAnchor),
            coverProportionalWidth,
            coverContainerView.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.coverMinWidth),
            coverContainerView.widthAnchor.constraint(lessThanOrEqualToConstant: Self.coverMaxWidth),
            coverContainerView.heightAnchor.constraint(
                equalTo: coverContainerView.widthAnchor,
                multiplier: Self.coverAspectRatio
            ),
            coverContainerView.bottomAnchor.constraint(lessThanOrEqualTo: heroRowView.bottomAnchor),
            coverBottomEqualsRow,

            coverPlaceholderImageView.centerXAnchor.constraint(equalTo: coverContainerView.centerXAnchor),
            coverPlaceholderImageView.centerYAnchor.constraint(equalTo: coverContainerView.centerYAnchor),

            coverImageView.topAnchor.constraint(equalTo: coverContainerView.topAnchor),
            coverImageView.leadingAnchor.constraint(equalTo: coverContainerView.leadingAnchor),
            coverImageView.trailingAnchor.constraint(equalTo: coverContainerView.trailingAnchor),
            coverImageView.bottomAnchor.constraint(equalTo: coverContainerView.bottomAnchor),

            infoStackView.centerYAnchor.constraint(equalTo: coverContainerView.centerYAnchor),
            infoStackView.topAnchor.constraint(greaterThanOrEqualTo: heroRowView.topAnchor),
            infoStackView.leadingAnchor.constraint(equalTo: coverContainerView.trailingAnchor, constant: 14),
            infoStackView.trailingAnchor.constraint(equalTo: heroRowView.trailingAnchor),
            infoStackView.bottomAnchor.constraint(lessThanOrEqualTo: heroRowView.bottomAnchor),

            actionButtonsStackView.topAnchor.constraint(equalTo: heroRowView.bottomAnchor, constant: 16),
            actionButtonsStackView.leadingAnchor.constraint(
                equalTo: contentView.leadingAnchor,
                constant: Self.horizontalInset
            ),
            actionButtonsStackView.trailingAnchor.constraint(
                equalTo: contentView.trailingAnchor,
                constant: -Self.horizontalInset
            ),
            watchButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.actionButtonHeight),
            favoriteButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.actionButtonHeight),
            watchButton.widthAnchor.constraint(
                equalTo: favoriteButton.widthAnchor,
                multiplier: Self.watchToFavoriteWidthRatio
            ),

            tabBarView.topAnchor.constraint(equalTo: actionButtonsStackView.bottomAnchor, constant: 16),
            tabBarView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            tabBarView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            tabContentTop,
            tabContentStackView.leadingAnchor.constraint(
                equalTo: contentView.leadingAnchor,
                constant: Self.horizontalInset
            ),
            tabContentStackView.trailingAnchor.constraint(
                equalTo: contentView.trailingAnchor,
                constant: -Self.horizontalInset
            ),
            contentBottom,

            fullScreenActivityIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            fullScreenActivityIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            fullScreenErrorStackView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            fullScreenErrorStackView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            fullScreenErrorStackView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            fullScreenErrorStackView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])

        updateSafeAreaDependentSpacing()
    }

    private func updateSafeAreaDependentSpacing() {
        let topInset = view.safeAreaInsets.top
        let bottomInset = view.safeAreaInsets.bottom
        headerTopConstraint?.constant = topInset + 8
        contentBottomConstraint?.constant = -(bottomInset + Self.bottomContentPadding)
        scrollView.verticalScrollIndicatorInsets = UIEdgeInsets(
            top: topInset,
            left: 0,
            bottom: bottomInset,
            right: 0
        )
    }

    // MARK: - Data Loading & Rendering

    private func applyInitialPreviewIfAvailable() {
        guard let preview else {
            scrollView.isHidden = true
            return
        }

        scrollView.isHidden = false

        let trimmedTitle = preview.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        currentTitle = (trimmedTitle?.isEmpty == false) ? trimmedTitle : nil
        titleLabel.text = currentTitle ?? ""

        configureMetadata(
            airDate: preview.airDate,
            ratingScore: preview.ratingScore,
            ratingTotal: preview.ratingTotal,
            isLoadingPlaceholder: true
        )

        if let coverURL = preview.coverURL {
            loadCover(from: coverURL)
        }

        overviewStackView.isHidden = true
        wikiStackView.isHidden = true
        statisticsStackView.isHidden = true
        updateVisibleTabContent(for: tabBarView.selectedTab)
    }

    private func loadSubjectDetail() {
        loadTask?.cancel()
        loadState = .loading

        let showsPreviewShell = preview != nil || subject != nil
        if showsPreviewShell {
            fullScreenActivityIndicator.stopAnimating()
            fullScreenErrorStackView.isHidden = true
            updateVisibleTabContent(for: tabBarView.selectedTab)
        } else {
            scrollView.isHidden = true
            fullScreenErrorStackView.isHidden = true
            fullScreenActivityIndicator.startAnimating()
        }

        let targetID = subjectID
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let fetched = try await self.client.fetchSubject(id: targetID)
                guard !Task.isCancelled else { return }
                self.loadTask = nil
                self.subject = fetched
                self.loadState = .loaded
                self.render(detail: fetched)
            } catch {
                guard !Task.isCancelled else { return }
                self.loadTask = nil
                self.handleLoadFailure(error)
            }
        }
    }

    private func render(detail: SubjectDetail) {
        fullScreenActivityIndicator.stopAnimating()
        fullScreenErrorStackView.isHidden = true
        inlineActivityIndicator.stopAnimating()
        inlineErrorStackView.isHidden = true

        scrollView.isHidden = false

        currentTitle = detail.displayTitle
        titleLabel.text = detail.displayTitle

        configureMetadata(
            airDate: detail.date,
            ratingScore: detail.rating.score,
            ratingTotal: detail.rating.total,
            isLoadingPlaceholder: false
        )

        if let coverURL = detail.preferredCoverURL {
            loadCover(from: coverURL)
        } else if currentCoverURL == nil {
            resetCoverToPlaceholder()
        }

        renderSummary(detail.summary)
        wikiInfoView.configure(with: detail.infobox ?? [])
        ratingDistributionView.configure(with: detail.rating)
        collectionStatsView.configure(with: detail.collection)
        renderTags(detail.tags)
        updateVisibleTabContent(for: tabBarView.selectedTab)
        updateNavigationTitleForScrollOffset()
    }

    private func loadEpisodes(reset: Bool) {
        if reset {
            episodesTask?.cancel()
            episodesTask = nil
            episodes = []
            episodesTotal = 0
            episodesNextOffset = 0
            hasMoreEpisodes = false
            isLoadingMoreEpisodes = false
            episodeSectionView.configure(state: .loading)
        } else {
            guard !isLoadingMoreEpisodes, hasMoreEpisodes, episodesTask == nil else { return }
            isLoadingMoreEpisodes = true
            episodeSectionView.configure(
                state: .loaded(
                    episodes: episodes,
                    total: episodesTotal,
                    hasMore: hasMoreEpisodes,
                    isLoadingMore: true
                )
            )
        }

        let targetID = subjectID
        let offset = episodesNextOffset
        let limit = Self.episodesPageSize
        episodesTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let page = try await self.client.fetchEpisodes(
                    subjectID: targetID,
                    type: nil,
                    limit: limit,
                    offset: offset
                )
                guard !Task.isCancelled else { return }
                self.episodesTask = nil

                var existingIDs = Set(self.episodes.map(\.id))
                for episode in page.data where existingIDs.insert(episode.id).inserted {
                    self.episodes.append(episode)
                }
                self.episodesNextOffset = offset + page.data.count
                self.episodesTotal = max(page.total, self.episodes.count)
                self.hasMoreEpisodes = !page.data.isEmpty && self.episodesNextOffset < page.total
                self.isLoadingMoreEpisodes = false
                self.episodeSectionView.configure(
                    state: .loaded(
                        episodes: self.episodes,
                        total: self.episodesTotal,
                        hasMore: self.hasMoreEpisodes,
                        isLoadingMore: false
                    )
                )
            } catch {
                guard !Task.isCancelled else { return }
                self.episodesTask = nil
                self.isLoadingMoreEpisodes = false
                BgmSubjectDetail.logger.e("Failed to load episodes for subject \(targetID) (reset=\(reset))", error: error)
                if reset {
                    let rawMessage = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                    let message = rawMessage.isEmpty ? "剧集信息加载失败，请稍后重试" : rawMessage
                    self.episodeSectionView.configure(state: .failed(message))
                } else {
                    self.episodeSectionView.configure(
                        state: .loaded(
                            episodes: self.episodes,
                            total: self.episodesTotal,
                            hasMore: self.hasMoreEpisodes,
                            isLoadingMore: false
                        )
                    )
                }
            }
        }
    }

    private func presentEpisodeDetail(_ episode: SubjectEpisode) {
        let sheetController = SubjectEpisodeDetailViewController.makeSheetNavigationController(for: episode)
        present(sheetController, animated: true)
    }

    private func handleLoadFailure(_ error: Error) {
        BgmSubjectDetail.logger.e("Failed to load subject \(subjectID) detail", error: error)
        fullScreenActivityIndicator.stopAnimating()
        inlineActivityIndicator.stopAnimating()

        let rawMessage = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = rawMessage.isEmpty ? "加载失败，请稍后重试" : rawMessage
        loadState = .failed(message)

        if preview != nil || subject != nil {
            updateVisibleTabContent(for: tabBarView.selectedTab)
        } else {
            fullScreenErrorLabel.text = message
            fullScreenErrorStackView.isHidden = false
            scrollView.isHidden = true
        }
    }

    private func configureMetadata(
        airDate: String?,
        ratingScore: Double?,
        ratingTotal: Int?,
        isLoadingPlaceholder: Bool
    ) {
        let trimmedDate = airDate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedDate.isEmpty {
            airDateValueLabel.text = trimmedDate
            airDateValueLabel.textColor = .tintColor
        } else {
            airDateValueLabel.text = isLoadingPlaceholder ? "--" : "未知"
            airDateValueLabel.textColor = .tertiaryLabel
        }

        if let ratingTotal, ratingTotal > 0 {
            ratingCaptionLabel.text = "\(ratingTotal) 人评分:"
        } else {
            ratingCaptionLabel.text = "评分:"
        }

        if let ratingScore, ratingScore > 0 {
            ratingValueLabel.text = String(format: "%.1f", ratingScore)
            ratingValueLabel.textColor = .tintColor
            ratingStarsView.configure(score: ratingScore)
        } else {
            ratingValueLabel.text = isLoadingPlaceholder ? "--" : "暂无"
            ratingValueLabel.textColor = .tertiaryLabel
            ratingStarsView.configure(score: nil)
        }
    }

    private func renderSummary(_ rawSummary: String) {
        let normalized = rawSummary
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        normalizedSummary = normalized
        isSummaryExpanded = false
        summaryTransitionToken = UUID()
        lastSummaryMeasuredWidth = 0
        summaryLabel.alpha = 1
        expandSummaryRow.alpha = 1

        if normalized.isEmpty {
            summaryLabel.attributedText = nil
            summaryLabel.text = "暂无简介"
            summaryLabel.textColor = .secondaryLabel
            summaryLabel.numberOfLines = 0
            expandSummaryRow.isHidden = true
            return
        }

        summaryLabel.textColor = .label
        summaryLabel.attributedText = makeSummaryAttributedText(normalized)
        summaryLabel.numberOfLines = Self.collapsedSummaryLineLimit
        setExpandSummaryButtonTitle("加载更多")
        view.setNeedsLayout()
        updateSummaryExpansionControlIfNeeded()
    }

    private func makeSummaryAttributedText(_ text: String) -> NSAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = Self.summaryLineSpacing
        paragraphStyle.lineBreakMode = .byTruncatingTail
        return NSAttributedString(
            string: text,
            attributes: [
                .font: Self.summaryFont,
                .foregroundColor: UIColor.label,
                .paragraphStyle: paragraphStyle,
            ]
        )
    }

    private func updateSummaryExpansionControlIfNeeded() {
        guard !normalizedSummary.isEmpty else {
            expandSummaryRow.isHidden = true
            return
        }
        let width = summaryLabel.bounds.width
        guard width > 0, abs(width - lastSummaryMeasuredWidth) > 0.5 else { return }
        lastSummaryMeasuredWidth = width

        let lineCount = Self.renderedLineCount(
            for: normalizedSummary,
            font: Self.summaryFont,
            lineSpacing: Self.summaryLineSpacing,
            constrainedToWidth: width
        )
        let needsToggle = lineCount > Self.collapsedSummaryLineLimit
        expandSummaryRow.isHidden = !needsToggle
        if !needsToggle {
            isSummaryExpanded = false
            summaryLabel.numberOfLines = 0
        } else {
            summaryLabel.numberOfLines = isSummaryExpanded ? 0 : Self.collapsedSummaryLineLimit
            setExpandSummaryButtonTitle(isSummaryExpanded ? "收起" : "加载更多")
        }
    }

    private func renderTags(_ tags: [SubjectTag]) {
        let validTags = tags.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        tagFlowView.configure(with: validTags)
        tagFlowView.isHidden = validTags.isEmpty
        emptyTagsLabel.isHidden = !validTags.isEmpty
    }

    private func updateVisibleTabContent(for tab: SubjectDetailTab) {
        tabContentTopConstraint?.constant = tab == .comments ? 6 : 18
        viewIfLoaded?.setNeedsLayout()

        switch tab {
        case .overview:
            placeholderTabView.isHidden = true
            commentsContainerView.isHidden = true
            wikiStackView.isHidden = true
            statisticsStackView.isHidden = true
            setContentStackVisibility(overviewStackView)
        case .wiki:
            placeholderTabView.isHidden = true
            commentsContainerView.isHidden = true
            overviewStackView.isHidden = true
            statisticsStackView.isHidden = true
            setContentStackVisibility(wikiStackView)
        case .statistics:
            placeholderTabView.isHidden = true
            commentsContainerView.isHidden = true
            overviewStackView.isHidden = true
            wikiStackView.isHidden = true
            setContentStackVisibility(statisticsStackView)
        case .comments:
            overviewStackView.isHidden = true
            wikiStackView.isHidden = true
            statisticsStackView.isHidden = true
            inlineStateContainer.isHidden = true
            inlineActivityIndicator.stopAnimating()
            inlineErrorStackView.isHidden = true

            if commentsView != nil {
                installCommentsViewIfNeeded()
                commentsContainerView.isHidden = false
                placeholderTabView.isHidden = true
            } else {
                let iconConfig = UIImage.SymbolConfiguration(pointSize: 26, weight: .regular)
                placeholderIconView.image = UIImage(systemName: tab.placeholderIconName, withConfiguration: iconConfig)
                placeholderMessageLabel.text = tab.placeholderMessage
                placeholderTabView.isHidden = false
                commentsContainerView.isHidden = true
            }
        }
    }

    private func notifyCommentsViewportChanged() {
        guard !isCommentsViewportCheckScheduled,
              viewIfLoaded?.window != nil,
              tabBarView.selectedTab == .comments,
              !commentsContainerView.isHidden else { return }

        // Coalesce scroll/layout events and measure only after pending content
        // height changes have been applied, outside the current layout pass.
        isCommentsViewportCheckScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.view.layoutIfNeeded()
            self.isCommentsViewportCheckScheduled = false
            guard self.view.window != nil,
                  self.tabBarView.selectedTab == .comments,
                  !self.commentsContainerView.isHidden else { return }
            self.onCommentsViewportChanged?(self.scrollView)
        }
    }

    /// Shows the given tab's content when loaded, or the shared inline loading/error state otherwise.
    private func setContentStackVisibility(_ stack: UIStackView) {
        guard subject != nil else {
            stack.isHidden = true
            switch loadState {
            case .idle, .loading:
                inlineStateContainer.isHidden = false
                inlineErrorStackView.isHidden = true
                inlineActivityIndicator.startAnimating()
            case .failed(let message):
                inlineStateContainer.isHidden = false
                inlineActivityIndicator.stopAnimating()
                inlineErrorLabel.text = message
                inlineErrorStackView.isHidden = false
            case .loaded:
                inlineStateContainer.isHidden = true
                inlineActivityIndicator.stopAnimating()
                inlineErrorStackView.isHidden = true
            }
            return
        }

        stack.isHidden = false
        inlineStateContainer.isHidden = true
        inlineActivityIndicator.stopAnimating()
        inlineErrorStackView.isHidden = true
    }

    private func setExpandSummaryButtonTitle(_ title: String) {
        guard var config = expandSummaryButton.configuration else { return }
        var titleAttributes = AttributeContainer()
        titleAttributes.font = UIFont.systemFont(ofSize: 14, weight: .medium)
        config.attributedTitle = AttributedString(title, attributes: titleAttributes)
        expandSummaryButton.configuration = config
    }

    // MARK: - Cover Image Loading

    private var currentDisplayScale: CGFloat {
        let scale = traitCollection.displayScale
        return scale > 0 ? scale : UIScreen.main.scale
    }

    private var coverTargetSize: CGSize {
        let size = coverContainerView.bounds.size
        if size.width > 0, size.height > 0 {
            return size
        }
        return CGSize(width: 200, height: 280)
    }

    private func loadCover(from url: URL) {
        if currentCoverURL == url, coverImageView.image != nil {
            return
        }
        coverImageTask?.cancel()
        coverImageTask = nil
        currentCoverURL = url

        let targetSize = coverTargetSize
        let scale = currentDisplayScale

        if let cached = imageLoader.cachedImage(for: url, targetSize: targetSize, scale: scale) {
            applyCoverImage(cached, animated: false)
            return
        }

        if coverImageView.image == nil {
            resetCoverToPlaceholder()
        }

        coverImageTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let image = await self.imageLoader.loadImage(
                from: url,
                targetSize: targetSize,
                scale: scale,
                priority: .userInitiated
            )
            guard !Task.isCancelled, self.currentCoverURL == url, let image else { return }
            self.applyCoverImage(image, animated: self.coverImageView.image == nil)
        }
    }

    private func resetCoverToPlaceholder() {
        coverImageView.layer.removeAllAnimations()
        coverPlaceholderImageView.layer.removeAllAnimations()
        backdropImageView.layer.removeAllAnimations()
        coverImageView.image = nil
        coverImageView.alpha = 0
        backdropImageView.image = nil
        backdropImageView.alpha = 0
        coverPlaceholderImageView.alpha = 1
        coverPlaceholderImageView.isHidden = false
    }

    private func applyCoverImage(_ image: UIImage, animated: Bool) {
        coverImageView.layer.removeAllAnimations()
        coverPlaceholderImageView.layer.removeAllAnimations()
        backdropImageView.layer.removeAllAnimations()

        coverImageView.image = image
        backdropImageView.image = Self.makeSoftBackdropImage(from: image)

        guard animated else {
            coverImageView.alpha = 1
            backdropImageView.alpha = 1
            coverPlaceholderImageView.alpha = 0
            coverPlaceholderImageView.isHidden = true
            return
        }

        coverImageView.alpha = 0
        backdropImageView.alpha = 0
        coverPlaceholderImageView.isHidden = false
        coverPlaceholderImageView.alpha = 1

        UIView.animate(
            withDuration: Self.coverRevealDuration,
            delay: 0,
            options: [.curveEaseOut, .allowUserInteraction]
        ) {
            self.coverImageView.alpha = 1
            self.backdropImageView.alpha = 1
            self.coverPlaceholderImageView.alpha = 0
        } completion: { finished in
            if finished, self.coverImageView.image != nil {
                self.coverPlaceholderImageView.isHidden = true
            }
        }
    }

    private func updateNavigationTitleForScrollOffset() {
        guard let currentTitle, !currentTitle.isEmpty, titleLabel.bounds.height > 0 else {
            if navigationItem.title != nil {
                navigationItem.title = nil
            }
            return
        }
        let titleBottomInView = titleLabel.convert(titleLabel.bounds, to: view).maxY
        let shouldShowBarTitle = titleBottomInView <= view.safeAreaInsets.top + 2
        let targetTitle: String? = shouldShowBarTitle ? currentTitle : nil
        if navigationItem.title != targetTitle {
            navigationItem.title = targetTitle
        }
    }

    // MARK: - Favorite Status

    private func refreshFavoriteState() {
        guard let favoriteStateProvider else { return }
        favoriteStateTask?.cancel()
        favoriteStateTask = Task { @MainActor [weak self] in
            let state = await favoriteStateProvider()
            guard let self, !Task.isCancelled else { return }
            self.favoriteStateTask = nil
            self.favoriteState = state
            self.applyFavoriteState(state)
        }
    }

    private func applyFavoriteState(_ state: SubjectFavoriteButtonState) {
        var config = UIButton.Configuration.tinted()
        config.cornerStyle = .large
        config.imagePadding = 6
        config.titleLineBreakMode = .byTruncatingTail
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)

        let defaultSymbol = state.isFavorited ? "heart.fill" : "heart"
        let symbolName = state.symbolName ?? defaultSymbol
        let symbolWeight: UIImage.SymbolWeight = state.isFavorited ? .semibold : .medium
        config.image = UIImage(
            systemName: symbolName,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: symbolWeight)
        )

        var titleAttributes = AttributeContainer()
        titleAttributes.font = UIFont.systemFont(
            ofSize: 15,
            weight: state.isFavorited ? .semibold : .medium
        )
        config.attributedTitle = AttributedString(state.title, attributes: titleAttributes)

        if state.isFavorited {
            let accent = state.accent.uiColor
            config.baseForegroundColor = accent
            config.baseBackgroundColor = accent
            config.background.strokeColor = accent.withAlphaComponent(0.35)
            config.background.strokeWidth = 1
        } else {
            config.background.strokeWidth = 0
        }

        favoriteButton.configuration = config
        favoriteButton.accessibilityValue = state.isFavorited ? state.title : "未收藏"
    }

    // MARK: - Actions

    @objc
    private func handleRetryTapped() {
        loadSubjectDetail()
        if episodes.isEmpty, episodesTask == nil {
            loadEpisodes(reset: true)
        }
    }

    @objc
    private func handleToggleSummaryTapped() {
        isSummaryExpanded.toggle()
        let token = UUID()
        summaryTransitionToken = token

        UIView.animate(
            withDuration: Self.summaryFadeOutDuration,
            delay: 0,
            options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]
        ) {
            self.summaryLabel.alpha = 0
            self.expandSummaryRow.alpha = 0
        } completion: { _ in
            guard self.summaryTransitionToken == token else { return }

            UIView.performWithoutAnimation {
                self.summaryLabel.numberOfLines = self.isSummaryExpanded ? 0 : Self.collapsedSummaryLineLimit
                self.setExpandSummaryButtonTitle(self.isSummaryExpanded ? "收起" : "加载更多")
                self.view.layoutIfNeeded()
            }

            UIView.animate(
                withDuration: Self.summaryFadeInDuration,
                delay: 0,
                options: [.curveEaseIn, .beginFromCurrentState, .allowUserInteraction]
            ) {
                self.summaryLabel.alpha = 1
                self.expandSummaryRow.alpha = 1
            }
        }
    }

    @objc
    private func handleFavoriteTapped() {
        onFavoriteTapped?(subject)
    }

    @objc
    private func handleWatchTapped() {
        onWatchTapped?(subject)
    }

    private func openSubjectPageInBrowser() {
        guard let url = URL(string: "https://bgm.tv/subject/\(subjectID)") else { return }
        BgmSubjectDetail.logger.v("Opening Bangumi subject page: \(url.absoluteString)")
        UIApplication.shared.open(url, options: [:]) { [weak self] success in
            guard !success, let self else { return }
            BgmSubjectDetail.logger.e("Failed to open Bangumi subject page: \(url.absoluteString)")
            let alert = UIAlertController(title: "无法打开链接", message: url.absoluteString, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default))
            self.present(alert, animated: true)
        }
    }

    // MARK: - Helpers

    private func makeStatBlock(caption: UILabel, valueView: UIView, spacing: CGFloat) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: [caption, valueView])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        return stack
    }

    private func makeRetryButton() -> UIButton {
        var config = UIButton.Configuration.filled()
        config.title = "重试"
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20)
        let button = UIButton(configuration: config)
        button.addTarget(self, action: #selector(handleRetryTapped), for: .touchUpInside)
        return button
    }

    private static func makeMetadataCaptionLabel(text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 13.5, weight: .regular)
        label.textColor = .secondaryLabel
        return label
    }

    private static func makeSectionHeaderLabel(text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 19, weight: .medium)
        label.textColor = .label
        return label
    }

    private static func makeErrorLabel() -> UILabel {
        let label = UILabel()
        label.font = .systemFont(ofSize: 15)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }

    /// Downscales the cover into a tiny bitmap so scaling it up beneath `UIVisualEffectView`
    /// yields a smooth, diffuse ambient wash at negligible cost.
    private static func makeSoftBackdropImage(from image: UIImage) -> UIImage {
        let targetSize = CGSize(width: 28, height: 39)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    /// Counts wrapped visual lines accurately using TextKit 1 line fragments.
    private static func renderedLineCount(
        for text: String,
        font: UIFont,
        lineSpacing: CGFloat,
        constrainedToWidth width: CGFloat
    ) -> Int {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = lineSpacing
        paragraphStyle.lineBreakMode = .byWordWrapping

        let storage = NSTextStorage(
            string: text,
            attributes: [
                .font: font,
                .paragraphStyle: paragraphStyle,
            ]
        )
        let layoutManager = NSLayoutManager()
        let textContainer = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        textContainer.lineFragmentPadding = 0
        textContainer.maximumNumberOfLines = 0
        layoutManager.addTextContainer(textContainer)
        storage.addLayoutManager(layoutManager)

        layoutManager.ensureLayout(for: textContainer)

        var lineCount = 0
        let glyphRange = layoutManager.glyphRange(for: textContainer)
        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { _, _, _, _, _ in
            lineCount += 1
        }
        return lineCount
    }
}

extension SubjectDetailViewController: UIScrollViewDelegate {
    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        backdropTopConstraint?.constant = min(scrollView.contentOffset.y, 0)
        updateNavigationTitleForScrollOffset()
        notifyCommentsViewportChanged()
    }
}

/// Vertical gradient overlay fading the blurred header cover smoothly into `.systemBackground`.
private final class GradientFadeView: UIView {
    override class var layerClass: AnyClass {
        CAGradientLayer.self
    }

    private var gradientLayer: CAGradientLayer {
        // Safe because `layerClass` returns `CAGradientLayer`.
        layer as! CAGradientLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        gradientLayer.locations = [0.0, 0.52, 0.85, 1.0]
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

    private func updateColors() {
        let base = UIColor.systemBackground.resolvedColor(with: traitCollection)
        gradientLayer.colors = [
            base.withAlphaComponent(0.08).cgColor,
            base.withAlphaComponent(0.35).cgColor,
            base.withAlphaComponent(0.9).cgColor,
            base.cgColor,
        ]
    }
}
#endif
