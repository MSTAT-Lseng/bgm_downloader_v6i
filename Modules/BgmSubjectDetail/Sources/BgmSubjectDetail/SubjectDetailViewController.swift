// BgmSubjectDetail
// Detail view controller presenting a full-bleed cover with dominant-color gradient transition,
// centered title and metadata pills, liquid glass action buttons, tabs, character carousel,
// expandable summary, and episode grid.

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
    private static let coverRevealDuration: TimeInterval = 0.24
    private static let collapsedSummaryLineLimit = 6
    private static let summaryFont = UIFont.systemFont(ofSize: 15, weight: .regular)
    private static let summaryLineSpacing: CGFloat = 5
    private static let summaryFadeOutDuration: TimeInterval = 0.12
    private static let summaryFadeInDuration: TimeInterval = 0.16
    private static let actionButtonHeight: CGFloat = 46
    private static let watchToFavoriteWidthRatio: CGFloat = 1.35
    private static let bottomContentPadding: CGFloat = 24
    private static let episodesPageSize = 200

    private static let coverPlaceholderIcon: UIImage? = {
        let config = UIImage.SymbolConfiguration(pointSize: 36, weight: .regular)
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
    private var currentThemePalette: SubjectThemePalette?
    private var normalizedSummary = ""
    private var isSummaryExpanded = false
    private var summaryTransitionToken = UUID()
    private var lastSummaryMeasuredWidth: CGFloat = 0
    private var lastHeroLayoutWidth: CGFloat = 0
    private var loadTask: Task<Void, Never>?
    private var charactersTask: Task<Void, Never>?
    private var episodesTask: Task<Void, Never>?
    private var coverImageTask: Task<Void, Never>?
    private var themeExtractionTask: Task<Void, Never>?
    private var favoriteStateTask: Task<Void, Never>?
    private var characters: [SubjectCharacter] = []
    private var episodes: [SubjectEpisode] = []
    private var episodesTotal = 0
    private var episodesNextOffset = 0
    private var hasMoreEpisodes = false
    private var isLoadingMoreEpisodes = false
    private var savedNavigationBarTintColor: UIColor?
    private var hasSavedNavigationBarTintColor = false
    private weak var styledNavigationController: UINavigationController?
    private var isViewVisible = false

    private var heroTopConstraint: NSLayoutConstraint?
    private var placeholderAreaTopConstraint: NSLayoutConstraint?
    private var backdropTopConstraint: NSLayoutConstraint?
    private var contentBottomConstraint: NSLayoutConstraint?
    private var tabContentTopConstraint: NSLayoutConstraint?
    private var isCommentsViewportCheckScheduled = false
    private let placeholderAreaGuide = UILayoutGuide()

    // MARK: - Scroll & Full-Bleed Backdrop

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
        view.backgroundColor = .clear
        view.clipsToBounds = true
        view.isUserInteractionEnabled = false
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let backdropPlaceholderIconView: UIImageView = {
        let imageView = UIImageView(image: SubjectDetailViewController.coverPlaceholderIcon)
        imageView.tintColor = .tertiaryLabel
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    private let backdropImageView: HeroBackdropImageView = {
        let view = HeroBackdropImageView()
        view.alpha = 0
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let backdropGradientView: GradientFadeView = {
        let view = GradientFadeView()
        view.isUserInteractionEnabled = false
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    // MARK: - Hero Header (Transition Zone)

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 24, weight: .bold)
        label.textColor = .label
        label.textAlignment = .center
        label.numberOfLines = 3
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private let metadataPillsView: SubjectMetadataPillsView = {
        let view = SubjectMetadataPillsView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private lazy var heroHeaderStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [titleLabel, metadataPillsView])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private lazy var watchButton: UIButton = {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(handleWatchTapped), for: .touchUpInside)
        return button
    }()

    private lazy var favoriteButton: UIButton = {
        let button = UIButton(type: .system)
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

    private let characterSectionView = SubjectCharacterSectionView()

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

        let stack = UIStackView(arrangedSubviews: [characterSectionView, summaryStack, episodeSectionView])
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
        charactersTask?.cancel()
        episodesTask?.cancel()
        coverImageTask?.cancel()
        themeExtractionTask?.cancel()
        favoriteStateTask?.cancel()
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        configureNavigationBar()
        setupViews()
        applyActionButtonConfigurations()
        applyTheme(nil, animated: false)
        applyInitialPreviewIfAvailable()
        loadSubjectDetail()
        loadCharacters()
        loadEpisodes(reset: true)
        refreshFavoriteState()
        BgmSubjectDetail.logger.v("SubjectDetailViewController loaded for subject \(subjectID)")
    }

    public override var preferredStatusBarStyle: UIStatusBarStyle {
        currentThemePalette?.locksToDarkMode == true ? .lightContent : .default
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isViewVisible = true
        applyNavigationBarTintAndStatusBar()
        updateNavigationTitleForScrollOffset()
        refreshFavoriteState()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isViewVisible = false
        let isPopping = isMovingFromParent
        let navController = navigationController ?? styledNavigationController
        let savedTint = hasSavedNavigationBarTintColor ? savedNavigationBarTintColor : nil
        let detailTint: UIColor? = currentThemePalette?.locksToDarkMode == true ? .white : savedTint

        if let coordinator = transitionCoordinator {
            coordinator.notifyWhenInteractionChanges { [weak self, weak navController] context in
                if context.isCancelled {
                    self?.isViewVisible = true
                    self?.updateNavigationTitleForScrollOffset()
                    navController?.navigationBar.tintColor = detailTint
                    navController?.setNeedsStatusBarAppearanceUpdate()
                    navController?.tabBarController?.setNeedsStatusBarAppearanceUpdate()
                } else {
                    if isPopping {
                        self?.navigationItem.title = nil
                    }
                    Self.restoreNavigationBarTint(savedTint, on: navController)
                }
            }
            coordinator.animate(alongsideTransition: { [weak self, weak navController] context in
                guard !context.isInteractive else { return }
                if isPopping {
                    self?.navigationItem.title = nil
                }
                Self.restoreNavigationBarTint(savedTint, on: navController)
            }, completion: { [weak self, weak navController] context in
                if context.isCancelled {
                    self?.isViewVisible = true
                    self?.updateNavigationTitleForScrollOffset()
                    navController?.navigationBar.tintColor = detailTint
                    navController?.setNeedsStatusBarAppearanceUpdate()
                    navController?.tabBarController?.setNeedsStatusBarAppearanceUpdate()
                } else {
                    Self.restoreNavigationBarTint(savedTint, on: navController)
                    self?.hasSavedNavigationBarTintColor = false
                    self?.savedNavigationBarTintColor = nil
                    self?.styledNavigationController = nil
                }
            })
        } else {
            if isPopping {
                navigationItem.title = nil
            }
            Self.restoreNavigationBarTint(savedTint, on: navController)
            hasSavedNavigationBarTintColor = false
            savedNavigationBarTintColor = nil
            styledNavigationController = nil
        }
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard !isViewVisible, hasSavedNavigationBarTintColor else { return }
        Self.restoreNavigationBarTint(
            savedNavigationBarTintColor,
            on: navigationController ?? styledNavigationController
        )
        hasSavedNavigationBarTintColor = false
        savedNavigationBarTintColor = nil
        styledNavigationController = nil
    }

    private func applyNavigationBarTintAndStatusBar() {
        setNeedsStatusBarAppearanceUpdate()
        navigationController?.setNeedsStatusBarAppearanceUpdate()
        navigationController?.tabBarController?.setNeedsStatusBarAppearanceUpdate()

        guard isViewVisible,
              let navController = navigationController,
              navController.topViewController === self
        else {
            return
        }
        if !hasSavedNavigationBarTintColor {
            savedNavigationBarTintColor = navController.navigationBar.tintColor
            hasSavedNavigationBarTintColor = true
            styledNavigationController = navController
        }
        navController.navigationBar.tintColor = currentThemePalette?.locksToDarkMode == true
            ? .white
            : savedNavigationBarTintColor
    }

    private static func restoreNavigationBarTint(
        _ tintColor: UIColor?,
        on navController: UINavigationController?
    ) {
        guard let navController else { return }
        navController.navigationBar.tintColor = tintColor
        navController.setNeedsStatusBarAppearanceUpdate()
        navController.tabBarController?.setNeedsStatusBarAppearanceUpdate()
    }

    public override func present(
        _ viewControllerToPresent: UIViewController,
        animated flag: Bool,
        completion: (() -> Void)? = nil
    ) {
        applyDarkSheetStyleIfNeeded(to: viewControllerToPresent)
        super.present(viewControllerToPresent, animated: flag, completion: completion)
    }

    private func applyDarkSheetStyleIfNeeded(to viewController: UIViewController) {
        guard currentThemePalette?.locksToDarkMode == true,
              let sheet = viewController.sheetPresentationController
        else {
            return
        }
        viewController.overrideUserInterfaceStyle = .dark
        if #available(iOS 17.0, *) {
            sheet.traitOverrides.userInterfaceStyle = .dark
        } else {
            sheet.overrideTraitCollection = UITraitCollection(userInterfaceStyle: .dark)
        }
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
        let width = view.bounds.width
        if width > 0, abs(width - lastHeroLayoutWidth) > 0.5 {
            lastHeroLayoutWidth = width
            updateSafeAreaDependentSpacing()
        }
        updateSummaryExpansionControlIfNeeded()
        notifyCommentsViewportChanged()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) else {
            return
        }
        updateTitleLegibilityShadow()
        applyActionButtonConfigurations()
        updateNavigationBarAppearance()
        if !normalizedSummary.isEmpty {
            summaryLabel.attributedText = makeSummaryAttributedText(normalizedSummary)
        }
    }

    // MARK: - Setup

    private func configureNavigationBar() {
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
        updateNavigationBarAppearance()
    }

    private func updateNavigationBarAppearance() {
        let primaryText = currentThemePalette?.primaryTextColor ?? .label
        let isDark = resolvedIsDarkAppearance

        let transparentAppearance = UINavigationBarAppearance()
        transparentAppearance.configureWithTransparentBackground()
        transparentAppearance.titleTextAttributes = [.foregroundColor: primaryText]

        let standardAppearance = UINavigationBarAppearance()
        if #available(iOS 26.0, *) {
            // Keep the bar background transparent on iOS 26+ without overriding
            // `UINavigationBar`/`UIBarAppearance` interface styles, preventing the shared
            // bar from latching dark after popping from a scrolled state.
            standardAppearance.configureWithTransparentBackground()
            standardAppearance.titleTextAttributes = [.foregroundColor: primaryText]
        } else {
            standardAppearance.configureWithDefaultBackground()
            standardAppearance.titleTextAttributes = [.foregroundColor: primaryText]
            if let palette = currentThemePalette {
                standardAppearance.backgroundEffect = UIBlurEffect(
                    style: isDark ? .systemChromeMaterialDark : .systemChromeMaterialLight
                )
                standardAppearance.backgroundColor = palette.backgroundColor.resolvedColor(with: traitCollection)
                    .withAlphaComponent(0.72)
            }
        }

        navigationItem.scrollEdgeAppearance = transparentAppearance
        navigationItem.standardAppearance = standardAppearance
        navigationItem.compactAppearance = standardAppearance
        navigationItem.rightBarButtonItem?.tintColor = currentThemePalette?.locksToDarkMode == true ? .white : nil
    }

    private func setupViews() {
        view.addSubview(scrollView)
        view.addSubview(fullScreenActivityIndicator)
        view.addSubview(fullScreenErrorStackView)

        scrollView.addSubview(contentView)

        backdropContainerView.addSubview(backdropPlaceholderIconView)
        backdropContainerView.addSubview(backdropImageView)
        backdropContainerView.addSubview(backdropGradientView)

        contentView.addSubview(backdropContainerView)
        contentView.addLayoutGuide(placeholderAreaGuide)
        contentView.addSubview(heroHeaderStackView)
        contentView.addSubview(actionButtonsStackView)
        contentView.addSubview(tabBarView)
        contentView.addSubview(tabContentStackView)

        tabContentStackView.addArrangedSubview(overviewStackView)
        tabContentStackView.addArrangedSubview(wikiStackView)
        tabContentStackView.addArrangedSubview(statisticsStackView)
        tabContentStackView.addArrangedSubview(placeholderTabView)
        tabContentStackView.addArrangedSubview(commentsContainerView)
        tabContentStackView.addArrangedSubview(inlineStateContainer)

        tabBarView.onSelectTab = { [weak self] tab in
            self?.updateVisibleTabContent(for: tab)
        }

        characterSectionView.onSelectCharacter = { [weak self] character in
            self?.presentCharacterDetail(character)
        }
        characterSectionView.onRetryTapped = { [weak self] in
            self?.loadCharacters()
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

        let initialReveal = heroArtworkRevealHeight(forWidth: view.bounds.width > 0 ? view.bounds.width : 390)
        let heroTop = heroHeaderStackView.topAnchor.constraint(
            equalTo: contentView.topAnchor,
            constant: view.safeAreaInsets.top + initialReveal
        )
        heroTopConstraint = heroTop

        let placeholderAreaTop = placeholderAreaGuide.topAnchor.constraint(
            equalTo: contentView.topAnchor,
            constant: view.safeAreaInsets.top
        )
        placeholderAreaTopConstraint = placeholderAreaTop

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
            backdropContainerView.bottomAnchor.constraint(equalTo: tabBarView.topAnchor),

            placeholderAreaTop,
            placeholderAreaGuide.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            placeholderAreaGuide.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            placeholderAreaGuide.bottomAnchor.constraint(equalTo: heroHeaderStackView.topAnchor),

            backdropPlaceholderIconView.centerXAnchor.constraint(equalTo: placeholderAreaGuide.centerXAnchor),
            backdropPlaceholderIconView.centerYAnchor.constraint(equalTo: placeholderAreaGuide.centerYAnchor),

            backdropImageView.topAnchor.constraint(equalTo: backdropContainerView.topAnchor),
            backdropImageView.leadingAnchor.constraint(equalTo: backdropContainerView.leadingAnchor),
            backdropImageView.trailingAnchor.constraint(equalTo: backdropContainerView.trailingAnchor),
            backdropImageView.bottomAnchor.constraint(equalTo: backdropContainerView.bottomAnchor),

            backdropGradientView.topAnchor.constraint(equalTo: backdropContainerView.topAnchor),
            backdropGradientView.leadingAnchor.constraint(equalTo: backdropContainerView.leadingAnchor),
            backdropGradientView.trailingAnchor.constraint(equalTo: backdropContainerView.trailingAnchor),
            backdropGradientView.bottomAnchor.constraint(equalTo: backdropContainerView.bottomAnchor),

            heroTop,
            heroHeaderStackView.leadingAnchor.constraint(
                equalTo: contentView.leadingAnchor,
                constant: Self.horizontalInset
            ),
            heroHeaderStackView.trailingAnchor.constraint(
                equalTo: contentView.trailingAnchor,
                constant: -Self.horizontalInset
            ),
            titleLabel.widthAnchor.constraint(equalTo: heroHeaderStackView.widthAnchor),
            metadataPillsView.widthAnchor.constraint(equalTo: heroHeaderStackView.widthAnchor),

            actionButtonsStackView.topAnchor.constraint(equalTo: heroHeaderStackView.bottomAnchor, constant: 16),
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

    private func heroArtworkRevealHeight(forWidth width: CGFloat) -> CGFloat {
        min(max(width * 0.56, 170), 270)
    }

    private func updateSafeAreaDependentSpacing() {
        let topInset = view.safeAreaInsets.top
        let bottomInset = view.safeAreaInsets.bottom
        let width = view.bounds.width > 0 ? view.bounds.width : 390
        placeholderAreaTopConstraint?.constant = topInset
        heroTopConstraint?.constant = topInset + heroArtworkRevealHeight(forWidth: width)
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

    private func loadCharacters() {
        charactersTask?.cancel()
        charactersTask = nil
        characterSectionView.configure(state: .loading)

        let targetID = subjectID
        charactersTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let fetched = try await self.client.fetchCharacters(subjectID: targetID)
                guard !Task.isCancelled else { return }
                self.charactersTask = nil
                self.characters = fetched
                self.characterSectionView.configure(state: .loaded(fetched))
                self.characterSectionView.applyTheme(self.currentThemePalette)
            } catch {
                guard !Task.isCancelled else { return }
                self.charactersTask = nil
                BgmSubjectDetail.logger.e("Failed to load characters for subject \(targetID)", error: error)
                let rawMessage = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                let message = rawMessage.isEmpty ? "角色信息加载失败，请稍后重试" : rawMessage
                self.characterSectionView.configure(state: .failed(message))
                self.characterSectionView.applyTheme(self.currentThemePalette)
            }
        }
    }

    private func presentCharacterDetail(_ character: SubjectCharacter) {
        guard presentedViewController == nil else { return }
        let sheetController = SubjectCharacterDetailViewController.makeSheetNavigationController(
            for: character,
            imageLoader: imageLoader
        )
        present(sheetController, animated: true)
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
        var items: [SubjectMetadataPillItem] = []

        let trimmedDate = airDate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedDate.isEmpty {
            items.append(SubjectMetadataPillItem(text: trimmedDate, symbolName: nil, isMuted: false))
        } else {
            items.append(SubjectMetadataPillItem(
                text: isLoadingPlaceholder ? "--" : "未知",
                symbolName: nil,
                isMuted: true
            ))
        }

        let hasScore = (ratingScore ?? 0) > 0
        if let ratingScore, ratingScore > 0 {
            items.append(SubjectMetadataPillItem(
                text: String(format: "%.1f", ratingScore),
                symbolName: "star.fill",
                isMuted: false,
                usesStarTint: true
            ))
        } else if isLoadingPlaceholder {
            items.append(SubjectMetadataPillItem(
                text: "--",
                symbolName: "star.fill",
                isMuted: true
            ))
        } else {
            items.append(SubjectMetadataPillItem(
                text: "暂无评分",
                symbolName: nil,
                isMuted: true
            ))
        }

        if let ratingTotal, ratingTotal > 0 {
            items.append(SubjectMetadataPillItem(
                text: "\(ratingTotal) 人评分",
                symbolName: nil,
                isMuted: false
            ))
        } else if isLoadingPlaceholder {
            items.append(SubjectMetadataPillItem(
                text: "-- 人评分",
                symbolName: nil,
                isMuted: true
            ))
        } else if hasScore {
            items.append(SubjectMetadataPillItem(
                text: "0 人评分",
                symbolName: nil,
                isMuted: true
            ))
        }

        metadataPillsView.configure(with: items, palette: currentThemePalette)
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
            summaryLabel.textColor = currentThemePalette?.secondaryTextColor ?? .secondaryLabel
            summaryLabel.numberOfLines = 0
            expandSummaryRow.isHidden = true
            return
        }

        summaryLabel.textColor = currentThemePalette?.primaryTextColor ?? .label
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
        let textColor = currentThemePalette?.primaryTextColor ?? .label
        return NSAttributedString(
            string: text,
            attributes: [
                .font: Self.summaryFont,
                .foregroundColor: textColor,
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
        config.baseForegroundColor = currentThemePalette?.accentColor ?? .tintColor
        expandSummaryButton.configuration = config
    }

    // MARK: - Cover Image Loading & Adaptive Theme

    private var currentDisplayScale: CGFloat {
        let scale = traitCollection.displayScale
        return scale > 0 ? scale : UIScreen.main.scale
    }

    private var backdropTargetSize: CGSize {
        let width = max(view.bounds.width, UIScreen.main.bounds.width, 390)
        return CGSize(width: width, height: width * 1.35)
    }

    private func loadCover(from url: URL) {
        if currentCoverURL == url, backdropImageView.image != nil {
            return
        }
        coverImageTask?.cancel()
        coverImageTask = nil
        currentCoverURL = url

        let targetSize = backdropTargetSize
        let scale = currentDisplayScale

        if let cached = imageLoader.cachedImage(for: url, targetSize: targetSize, scale: scale) {
            applyCoverImage(cached, sourceURL: url, animated: false)
            return
        }

        if backdropImageView.image == nil {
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
            self.applyCoverImage(image, sourceURL: url, animated: self.backdropImageView.image == nil)
        }
    }

    private func resetCoverToPlaceholder() {
        backdropImageView.layer.removeAllAnimations()
        backdropPlaceholderIconView.layer.removeAllAnimations()
        backdropImageView.image = nil
        backdropImageView.alpha = 0
        backdropPlaceholderIconView.alpha = 1
        backdropPlaceholderIconView.isHidden = false
    }

    private func applyCoverImage(_ image: UIImage, sourceURL: URL, animated: Bool) {
        backdropImageView.layer.removeAllAnimations()
        backdropPlaceholderIconView.layer.removeAllAnimations()

        backdropImageView.image = image

        if animated {
            backdropImageView.alpha = 0
            backdropPlaceholderIconView.isHidden = false
            backdropPlaceholderIconView.alpha = 1

            UIView.animate(
                withDuration: Self.coverRevealDuration,
                delay: 0,
                options: [.curveEaseOut, .allowUserInteraction]
            ) {
                self.backdropImageView.alpha = 1
                self.backdropPlaceholderIconView.alpha = 0
            } completion: { finished in
                if finished, self.backdropImageView.image != nil {
                    self.backdropPlaceholderIconView.isHidden = true
                }
            }
        } else {
            backdropImageView.alpha = 1
            backdropPlaceholderIconView.alpha = 0
            backdropPlaceholderIconView.isHidden = true
        }

        if let cachedPalette = SubjectCoverColorAnalyzer.cachedPalette(for: sourceURL) {
            themeExtractionTask?.cancel()
            themeExtractionTask = nil
            applyTheme(cachedPalette, animated: false)
            return
        }

        guard let cgImage = image.cgImage else { return }
        themeExtractionTask?.cancel()
        themeExtractionTask = Task.detached(priority: .userInitiated) { [weak self] in
            let palette = SubjectCoverColorAnalyzer.analyze(cgImage: cgImage, cacheKey: sourceURL)
            guard let palette, !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled, self.currentCoverURL == sourceURL else { return }
                self.themeExtractionTask = nil
                self.applyTheme(palette, animated: true)
            }
        }
    }

    private var resolvedIsDarkAppearance: Bool {
        if currentThemePalette?.locksToDarkMode == true {
            return true
        }
        return traitCollection.userInterfaceStyle == .dark
    }

    private func applyTheme(_ palette: SubjectThemePalette?, animated: Bool) {
        currentThemePalette = palette

        let userInterfaceStyle = palette?.preferredUserInterfaceStyle ?? .unspecified
        overrideUserInterfaceStyle = userInterfaceStyle
        applyNavigationBarTintAndStatusBar()
        if let presented = presentedViewController {
            applyDarkSheetStyleIfNeeded(to: presented)
        }

        let background = palette?.backgroundColor ?? .systemBackground
        let accent = palette?.accentColor
        let primaryText = palette?.primaryTextColor ?? .label
        let secondaryText = palette?.secondaryTextColor ?? .secondaryLabel
        let tertiaryText = palette?.tertiaryTextColor ?? .tertiaryLabel

        view.tintColor = accent

        let applyBackground = {
            self.view.backgroundColor = background
            self.backdropGradientView.setFadeColor(background)
        }
        if animated {
            UIView.animate(
                withDuration: 0.28,
                delay: 0,
                options: [.curveEaseOut, .allowUserInteraction]
            ) {
                applyBackground()
            }
        } else {
            applyBackground()
        }

        titleLabel.textColor = primaryText
        updateTitleLegibilityShadow()
        metadataPillsView.applyTheme(palette)
        applyActionButtonConfigurations()
        tabBarView.applyTheme(accentColor: accent, inactiveColor: secondaryText)
        characterSectionView.applyTheme(palette)

        summaryHeaderLabel.textColor = primaryText
        if normalizedSummary.isEmpty {
            summaryLabel.textColor = secondaryText
        } else {
            summaryLabel.textColor = primaryText
            summaryLabel.attributedText = makeSummaryAttributedText(normalizedSummary)
        }
        if var config = expandSummaryButton.configuration {
            config.baseForegroundColor = accent ?? .tintColor
            expandSummaryButton.configuration = config
        }

        tagsHeaderLabel.textColor = primaryText
        emptyTagsLabel.textColor = secondaryText
        placeholderIconView.tintColor = tertiaryText
        placeholderMessageLabel.textColor = secondaryText
        backdropPlaceholderIconView.tintColor = tertiaryText
        inlineActivityIndicator.color = secondaryText
        inlineErrorLabel.textColor = secondaryText
        fullScreenActivityIndicator.color = secondaryText
        fullScreenErrorLabel.textColor = secondaryText

        updateNavigationBarAppearance()
    }

    private func updateTitleLegibilityShadow() {
        if resolvedIsDarkAppearance, backdropImageView.image != nil {
            titleLabel.layer.shadowColor = UIColor.black.cgColor
            titleLabel.layer.shadowOpacity = 0.35
            titleLabel.layer.shadowRadius = 4
            titleLabel.layer.shadowOffset = CGSize(width: 0, height: 1)
        } else {
            titleLabel.layer.shadowOpacity = 0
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

    // MARK: - Action Buttons (Liquid Glass)

    private func applyActionButtonConfigurations() {
        watchButton.configuration = makeWatchButtonConfiguration()
        applyFavoriteState(favoriteState)
    }

    private func makeWatchButtonConfiguration() -> UIButton.Configuration {
        let background = currentThemePalette?.watchButtonBackgroundColor ?? .tintColor

        var config: UIButton.Configuration
        if #available(iOS 26.0, *) {
            config = .prominentGlass()
        } else {
            config = .filled()
        }
        config.baseBackgroundColor = background
        config.baseForegroundColor = .white
        config.cornerStyle = .capsule
        config.image = UIImage(
            systemName: "play.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )?.withTintColor(.white, renderingMode: .alwaysOriginal)
        config.imageColorTransformer = UIConfigurationColorTransformer { _ in .white }
        config.imagePadding = 7
        config.titleLineBreakMode = .byTruncatingTail
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)

        var titleAttributes = AttributeContainer()
        titleAttributes.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        titleAttributes.foregroundColor = UIColor.white
        config.attributedTitle = AttributedString("开始观看", attributes: titleAttributes)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.foregroundColor = UIColor.white
            return outgoing
        }
        return config
    }

    private func makeFavoriteButtonConfiguration(for state: SubjectFavoriteButtonState) -> UIButton.Configuration {
        let defaultSymbol = state.isFavorited ? "heart.fill" : "heart"
        let symbolName = state.symbolName ?? defaultSymbol
        let symbolWeight: UIImage.SymbolWeight = state.isFavorited ? .semibold : .medium
        let favoriteAccent: UIColor?
        if state.isFavorited {
            favoriteAccent = state.accent == .tint ? (currentThemePalette?.accentColor ?? .tintColor) : state.accent.uiColor
        } else {
            favoriteAccent = nil
        }

        let primaryText = currentThemePalette?.primaryTextColor ?? .label
        let isDark = resolvedIsDarkAppearance
        let foreground = favoriteAccent ?? primaryText

        var config: UIButton.Configuration
        if #available(iOS 26.0, *) {
            config = .clearGlass()
            config.baseForegroundColor = foreground
            config.baseBackgroundColor = nil
        } else {
            config = .plain()
            config.baseForegroundColor = foreground
            config.background.visualEffect = UIBlurEffect(
                style: isDark ? .systemUltraThinMaterialDark : .systemUltraThinMaterialLight
            )
            config.background.backgroundColor = currentThemePalette?.glassFallbackFillColor
                ?? (isDark ? UIColor(white: 1.0, alpha: 0.10) : UIColor(white: 1.0, alpha: 0.45))
            if let favoriteAccent {
                config.background.strokeColor = favoriteAccent.withAlphaComponent(0.45)
            } else {
                config.background.strokeColor = currentThemePalette?.glassFallbackBorderColor
                    ?? (isDark ? UIColor(white: 1.0, alpha: 0.24) : UIColor(white: 0.0, alpha: 0.14))
            }
            config.background.strokeWidth = 0.75
        }

        config.cornerStyle = .capsule
        config.image = UIImage(
            systemName: symbolName,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: symbolWeight)
        )
        config.imagePadding = 7
        config.titleLineBreakMode = .byTruncatingTail
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)

        var titleAttributes = AttributeContainer()
        titleAttributes.font = UIFont.systemFont(
            ofSize: 15,
            weight: state.isFavorited ? .semibold : .medium
        )
        config.attributedTitle = AttributedString(state.title, attributes: titleAttributes)
        return config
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
        favoriteButton.configuration = makeFavoriteButtonConfiguration(for: state)
        favoriteButton.accessibilityValue = state.isFavorited ? state.title : "未收藏"
    }

    // MARK: - Actions

    @objc
    private func handleRetryTapped() {
        loadSubjectDetail()
        if characters.isEmpty, charactersTask == nil {
            loadCharacters()
        }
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

    private func makeRetryButton() -> UIButton {
        var config = UIButton.Configuration.filled()
        config.title = "重试"
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20)
        let button = UIButton(configuration: config)
        button.addTarget(self, action: #selector(handleRetryTapped), for: .touchUpInside)
        return button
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

// MARK: - Backdrop Views

/// Renders the unblurred hero cover with gentle top-biased aspect-fill for portrait art.
private final class HeroBackdropImageView: UIView {
    var image: UIImage? {
        didSet {
            imageView.image = image
            setNeedsLayout()
        }
    }

    private let imageView: UIImageView = {
        let view = UIImageView()
        view.contentMode = .scaleToFill
        view.clipsToBounds = true
        return view
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isUserInteractionEnabled = false
        addSubview(imageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let image, image.size.width > 0, image.size.height > 0,
              bounds.width > 0, bounds.height > 0
        else {
            imageView.frame = bounds
            return
        }

        let viewWidth = bounds.width
        let viewHeight = bounds.height
        let imageAspect = image.size.width / image.size.height
        let viewAspect = viewWidth / viewHeight

        let scaledWidth: CGFloat
        let scaledHeight: CGFloat
        let originX: CGFloat
        let originY: CGFloat

        if imageAspect > viewAspect {
            scaledHeight = viewHeight
            scaledWidth = viewHeight * imageAspect
            originX = -(scaledWidth - viewWidth) / 2.0
            originY = 0
        } else {
            scaledWidth = viewWidth
            scaledHeight = viewWidth / imageAspect
            originX = 0
            let excessHeight = scaledHeight - viewHeight
            originY = -min(excessHeight * 0.18, excessHeight)
        }

        imageView.frame = CGRect(x: originX, y: originY, width: scaledWidth, height: scaledHeight)
    }
}

/// Multi-stop vertical gradient fading the crisp hero cover seamlessly into the page theme background.
private final class GradientFadeView: UIView {
    override class var layerClass: AnyClass {
        CAGradientLayer.self
    }

    private var gradientLayer: CAGradientLayer {
        // Safe because `layerClass` returns `CAGradientLayer`.
        layer as! CAGradientLayer
    }

    private var fadeBaseColor: UIColor = .systemBackground

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        gradientLayer.locations = [0.0, 0.38, 0.56, 0.72, 0.86, 0.96, 1.0]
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

    func setFadeColor(_ color: UIColor) {
        fadeBaseColor = color
        updateColors()
    }

    private func updateColors() {
        let base = fadeBaseColor.resolvedColor(with: traitCollection)
        gradientLayer.colors = [
            base.withAlphaComponent(0.0).cgColor,
            base.withAlphaComponent(0.0).cgColor,
            base.withAlphaComponent(0.26).cgColor,
            base.withAlphaComponent(0.68).cgColor,
            base.withAlphaComponent(0.92).cgColor,
            base.withAlphaComponent(0.99).cgColor,
            base.cgColor,
        ]
    }
}

// MARK: - Metadata Pills

private struct SubjectMetadataPillItem {
    let text: String
    let symbolName: String?
    let isMuted: Bool
    var usesStarTint: Bool = false
}

/// Self-sizing centered wrapping layout of metadata pills (air date, rating, rating count).
private final class SubjectMetadataPillsView: UIView {
    private static let horizontalSpacing: CGFloat = 8
    private static let verticalSpacing: CGFloat = 8

    private var pillViews: [MetadataPillView] = []
    private var currentPalette: SubjectThemePalette?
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

    func configure(with items: [SubjectMetadataPillItem], palette: SubjectThemePalette?) {
        currentPalette = palette
        pillViews.forEach { $0.removeFromSuperview() }
        pillViews.removeAll()

        for item in items {
            let pill = MetadataPillView(item: item)
            pill.applyTheme(palette)
            addSubview(pill)
            pillViews.append(pill)
        }

        cachedWidth = 0
        updateLayout(forWidth: bounds.width)
        setNeedsLayout()
    }

    func applyTheme(_ palette: SubjectThemePalette?) {
        currentPalette = palette
        for pill in pillViews {
            pill.applyTheme(palette)
        }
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

        guard !pillViews.isEmpty else {
            cachedWidth = width
            if cachedHeight != 0 {
                cachedHeight = 0
                invalidateIntrinsicContentSize()
            }
            return
        }

        // Group pills into wrapped rows so each row can be centered independently.
        var rows: [[(view: MetadataPillView, size: CGSize)]] = []
        var currentRow: [(view: MetadataPillView, size: CGSize)] = []
        var currentRowWidth: CGFloat = 0

        for pill in pillViews {
            let fitted = pill.preferredSize(maxWidth: width)
            let size = CGSize(width: min(fitted.width, width), height: fitted.height)
            let additionalWidth = currentRow.isEmpty ? size.width : Self.horizontalSpacing + size.width
            if !currentRow.isEmpty, currentRowWidth + additionalWidth > width {
                rows.append(currentRow)
                currentRow = [(pill, size)]
                currentRowWidth = size.width
            } else {
                currentRow.append((pill, size))
                currentRowWidth += additionalWidth
            }
        }
        if !currentRow.isEmpty {
            rows.append(currentRow)
        }

        var originY: CGFloat = 0
        for row in rows {
            let rowWidth = row.reduce(CGFloat(0)) { $0 + $1.size.width }
                + CGFloat(max(row.count - 1, 0)) * Self.horizontalSpacing
            let rowHeight = row.map { $0.size.height }.max() ?? 0
            var originX = max((width - rowWidth) / 2.0, 0)

            for entry in row {
                let y = originY + (rowHeight - entry.size.height) / 2.0
                entry.view.frame = CGRect(x: originX, y: y, width: entry.size.width, height: entry.size.height)
                originX += entry.size.width + Self.horizontalSpacing
            }
            originY += rowHeight + Self.verticalSpacing
        }

        let totalHeight = max(ceil(originY - Self.verticalSpacing), 0)
        cachedWidth = width
        if abs(cachedHeight - totalHeight) > 0.5 {
            cachedHeight = totalHeight
            invalidateIntrinsicContentSize()
        }
    }
}

/// Compact rounded pill displaying one piece of hero metadata.
private final class MetadataPillView: UIView {
    private static let horizontalPadding: CGFloat = 10
    private static let verticalPadding: CGFloat = 5
    private static let contentSpacing: CGFloat = 4

    private let item: SubjectMetadataPillItem
    private var currentPalette: SubjectThemePalette?

    private let stackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = MetadataPillView.contentSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private let label: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        return label
    }()

    private let iconView: UIImageView = {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFit
        imageView.isHidden = true
        return imageView
    }()

    init(item: SubjectMetadataPillItem) {
        self.item = item
        super.init(frame: .zero)

        layer.cornerRadius = 9
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        clipsToBounds = true

        label.text = item.text
        stackView.addArrangedSubview(label)

        if let symbolName = item.symbolName {
            let config = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
            iconView.image = UIImage(systemName: symbolName, withConfiguration: config)
            iconView.setContentHuggingPriority(.required, for: .horizontal)
            iconView.setContentCompressionResistancePriority(.required, for: .horizontal)
            iconView.isHidden = false
            stackView.addArrangedSubview(iconView)
        }

        isAccessibilityElement = true
        accessibilityLabel = item.text

        addSubview(stackView)
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: topAnchor, constant: Self.verticalPadding),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.horizontalPadding),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.horizontalPadding),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.verticalPadding),
        ])

        applyTheme(nil)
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
        updateBorderColor()
    }

    func applyTheme(_ palette: SubjectThemePalette?) {
        currentPalette = palette
        backgroundColor = palette?.metadataPillBackgroundColor ?? .secondarySystemFill
        updateBorderColor()

        let textColor: UIColor
        if item.isMuted {
            textColor = palette?.secondaryTextColor ?? .secondaryLabel
        } else {
            textColor = palette?.primaryTextColor ?? .label
        }
        label.textColor = textColor

        if item.usesStarTint {
            iconView.tintColor = palette?.ratingStarColor ?? .systemYellow
        } else {
            iconView.tintColor = palette?.tertiaryTextColor ?? .tertiaryLabel
        }
    }

    func preferredSize(maxWidth: CGFloat) -> CGSize {
        let iconSize = iconView.isHidden ? .zero : iconView.intrinsicContentSize
        let iconTotalWidth = iconView.isHidden ? 0 : (ceil(iconSize.width) + Self.contentSpacing)
        let availableTextWidth = max(maxWidth - Self.horizontalPadding * 2 - iconTotalWidth, 0)
        let textSize = label.sizeThatFits(
            CGSize(width: availableTextWidth, height: .greatestFiniteMagnitude)
        )
        return CGSize(
            width: ceil(textSize.width) + iconTotalWidth + Self.horizontalPadding * 2,
            height: max(ceil(textSize.height), ceil(iconSize.height)) + Self.verticalPadding * 2
        )
    }

    private func updateBorderColor() {
        let color = currentPalette?.metadataPillBorderColor ?? .separator
        layer.borderColor = color.resolvedColor(with: traitCollection).cgColor
    }
}
#endif
