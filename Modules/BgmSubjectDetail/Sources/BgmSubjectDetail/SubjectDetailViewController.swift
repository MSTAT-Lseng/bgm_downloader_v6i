// BgmSubjectDetail
// Detail view controller presenting a subject's cover, metadata, tab bar,
// expandable summary, tag chips, and floating watch action button.

#if canImport(UIKit)
import UIKit

/// Optional initial preview data rendered while full details are fetched from the API.
public struct SubjectDetailPreview: Equatable, Sendable {
    public let title: String?
    public let coverURL: URL?
    public let airDate: String?
    public let ratingScore: Double?
    public let ratingTotal: Int?
    public let rank: Int?

    public init(
        title: String? = nil,
        coverURL: URL? = nil,
        airDate: String? = nil,
        ratingScore: Double? = nil,
        ratingTotal: Int? = nil,
        rank: Int? = nil
    ) {
        self.title = title
        self.coverURL = coverURL
        self.airDate = airDate
        self.ratingScore = ratingScore
        self.ratingTotal = ratingTotal
        self.rank = rank
    }
}

/// Entry view controller displaying full Bangumi subject details.
public final class SubjectDetailViewController: UIViewController {
    private static let horizontalInset: CGFloat = 16
    private static let coverAspectRatio: CGFloat = 1.4
    private static let coverWidthRatio: CGFloat = 0.41
    private static let coverMinWidth: CGFloat = 120
    private static let coverMaxWidth: CGFloat = 220
    private static let coverCornerRadius: CGFloat = 14
    private static let coverRevealDuration: TimeInterval = 0.22
    private static let collapsedSummaryLineLimit = 6
    private static let summaryFont = UIFont.systemFont(ofSize: 15, weight: .regular)
    private static let summaryLineSpacing: CGFloat = 5
    private static let fabCornerRadius: CGFloat = 16
    private static let fabBottomClearance: CGFloat = 88

    private static let coverPlaceholderIcon: UIImage? = {
        let config = UIImage.SymbolConfiguration(pointSize: 32, weight: .regular)
        return UIImage(systemName: "photo", withConfiguration: config)
    }()

    private let subjectID: Int
    private let preview: SubjectDetailPreview?
    private let client: SubjectDetailClient
    private let imageLoader: SubjectCoverImageLoader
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
    private var currentTitle: String?
    private var currentCoverURL: URL?
    private var normalizedSummary = ""
    private var isSummaryExpanded = false
    private var lastSummaryMeasuredWidth: CGFloat = 0
    private var loadTask: Task<Void, Never>?
    private var coverImageTask: Task<Void, Never>?

    private var headerTopConstraint: NSLayoutConstraint?
    private var backdropTopConstraint: NSLayoutConstraint?
    private var contentBottomConstraint: NSLayoutConstraint?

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
        label.font = .systemFont(ofSize: 26, weight: .medium)
        label.textColor = .label
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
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
        label.font = .monospacedDigitSystemFont(ofSize: 21, weight: .semibold)
        label.textColor = .tintColor
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.78
        return label
    }()

    private let ratingCaptionLabel = SubjectDetailViewController.makeMetadataCaptionLabel(text: "评分:")
    private let ratingValueLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 19, weight: .semibold)
        label.textColor = .tintColor
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }()
    private let ratingStarsView = SubjectRatingStarsView()

    private let rankCaptionLabel = SubjectDetailViewController.makeMetadataCaptionLabel(text: "Bangumi Ranked:")
    private let rankValueLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 21, weight: .semibold)
        label.textColor = .tintColor
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.78
        return label
    }()

    private lazy var favoriteButton: UIButton = {
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.image = UIImage(
            systemName: "heart",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        )
        config.imagePadding = 6
        config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 26, bottom: 10, trailing: 28)
        var titleAttributes = AttributeContainer()
        titleAttributes.font = UIFont.systemFont(ofSize: 15, weight: .medium)
        config.attributedTitle = AttributedString("未追", attributes: titleAttributes)

        let button = UIButton(configuration: config)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(handleFavoriteTapped), for: .touchUpInside)
        return button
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

    private lazy var overviewStackView: UIStackView = {
        let summaryStack = UIStackView(arrangedSubviews: [summaryHeaderLabel, summaryLabel, expandSummaryRow])
        summaryStack.axis = .vertical
        summaryStack.spacing = 10
        summaryStack.setCustomSpacing(4, after: summaryLabel)

        let tagsStack = UIStackView(arrangedSubviews: [tagsHeaderLabel, tagFlowView, emptyTagsLabel])
        tagsStack.axis = .vertical
        tagsStack.spacing = 12

        let stack = UIStackView(arrangedSubviews: [summaryStack, tagsStack])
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

    // MARK: - Floating Action Button

    private let watchButtonShadowContainer: UIView = {
        let view = UIView()
        view.backgroundColor = .clear
        view.layer.shadowColor = UIColor.black.cgColor
        view.layer.shadowRadius = 10
        view.layer.shadowOffset = CGSize(width: 0, height: 4)
        view.layer.shadowOpacity = 0.16
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let watchButtonBackingView: UIView = {
        let view = UIView()
        view.backgroundColor = .systemBackground
        view.layer.cornerRadius = SubjectDetailViewController.fabCornerRadius
        view.layer.cornerCurve = .continuous
        view.clipsToBounds = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private lazy var watchButton: UIButton = {
        var config = UIButton.Configuration.tinted()
        config.cornerStyle = .fixed
        config.background.cornerRadius = SubjectDetailViewController.fabCornerRadius
        config.image = UIImage(
            systemName: "play.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )
        config.imagePadding = 10
        config.contentInsets = NSDirectionalEdgeInsets(top: 15, leading: 20, bottom: 15, trailing: 22)
        var titleAttributes = AttributeContainer()
        titleAttributes.font = UIFont.systemFont(ofSize: 15, weight: .medium)
        config.attributedTitle = AttributedString("开始观看", attributes: titleAttributes)

        let button = UIButton(configuration: config)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(handleWatchTapped), for: .touchUpInside)
        return button
    }()

    // MARK: - Lifecycle

    public init(
        subjectID: Int,
        preview: SubjectDetailPreview? = nil,
        client: SubjectDetailClient = SubjectDetailClient(),
        onFavoriteTapped: ((SubjectDetail?) -> Void)? = nil,
        onWatchTapped: ((SubjectDetail?) -> Void)? = nil,
        onMoreTapped: ((SubjectDetail?) -> Void)? = nil
    ) {
        self.subjectID = subjectID
        self.preview = preview
        self.client = client
        self.imageLoader = .shared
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
        coverImageTask?.cancel()
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        configureNavigationBar()
        setupViews()
        updateFloatingButtonShadowAppearance()
        applyInitialPreviewIfAvailable()
        loadSubjectDetail()
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateSafeAreaDependentSpacing()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateFloatingButtonShadowPath()
        updateSummaryExpansionControlIfNeeded()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) else {
            return
        }
        updateFloatingButtonShadowAppearance()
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

        let moreItem = UIBarButtonItem(
            image: UIImage(systemName: "ellipsis"),
            style: .plain,
            target: self,
            action: #selector(handleMoreTapped)
        )
        moreItem.accessibilityLabel = "更多"
        navigationItem.rightBarButtonItem = moreItem
    }

    private func setupViews() {
        view.addSubview(scrollView)
        view.addSubview(watchButtonShadowContainer)
        view.addSubview(fullScreenActivityIndicator)
        view.addSubview(fullScreenErrorStackView)

        scrollView.addSubview(contentView)

        backdropContainerView.addSubview(backdropImageView)
        backdropContainerView.addSubview(backdropBlurView)
        backdropContainerView.addSubview(backdropGradientView)

        contentView.addSubview(backdropContainerView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(heroRowView)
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
        let rankStack = makeStatBlock(caption: rankCaptionLabel, valueView: rankValueLabel, spacing: 2)

        let metadataStackView = UIStackView(arrangedSubviews: [airDateStack, ratingStack, rankStack])
        metadataStackView.axis = .vertical
        metadataStackView.alignment = .leading
        metadataStackView.spacing = 12
        metadataStackView.translatesAutoresizingMaskIntoConstraints = false

        heroRowView.addSubview(metadataStackView)
        heroRowView.addSubview(favoriteButton)

        tabContentStackView.addArrangedSubview(overviewStackView)
        tabContentStackView.addArrangedSubview(placeholderTabView)
        tabContentStackView.addArrangedSubview(inlineStateContainer)

        watchButtonShadowContainer.addSubview(watchButtonBackingView)
        watchButtonBackingView.addSubview(watchButton)

        tabBarView.onSelectTab = { [weak self] tab in
            self?.updateVisibleTabContent(for: tab)
        }

        let headerTop = titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12)
        headerTopConstraint = headerTop

        let backdropTop = backdropContainerView.topAnchor.constraint(equalTo: contentView.topAnchor)
        backdropTopConstraint = backdropTop

        let contentBottom = tabContentStackView.bottomAnchor.constraint(
            equalTo: contentView.bottomAnchor,
            constant: -Self.fabBottomClearance
        )
        contentBottomConstraint = contentBottom

        let coverProportionalWidth = coverContainerView.widthAnchor.constraint(
            equalTo: heroRowView.widthAnchor,
            multiplier: Self.coverWidthRatio
        )
        coverProportionalWidth.priority = .defaultHigh

        let coverBottomEqualsRow = coverContainerView.bottomAnchor.constraint(
            equalTo: heroRowView.bottomAnchor
        )
        coverBottomEqualsRow.priority = .defaultHigh

        let safeGuide = view.safeAreaLayoutGuide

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
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.horizontalInset),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Self.horizontalInset),

            heroRowView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 16),
            heroRowView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.horizontalInset),
            heroRowView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Self.horizontalInset),

            coverContainerView.topAnchor.constraint(equalTo: heroRowView.topAnchor),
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

            metadataStackView.topAnchor.constraint(equalTo: heroRowView.topAnchor, constant: 2),
            metadataStackView.leadingAnchor.constraint(equalTo: coverContainerView.trailingAnchor, constant: 16),
            metadataStackView.trailingAnchor.constraint(equalTo: heroRowView.trailingAnchor),

            favoriteButton.topAnchor.constraint(greaterThanOrEqualTo: metadataStackView.bottomAnchor, constant: 14),
            favoriteButton.leadingAnchor.constraint(equalTo: coverContainerView.trailingAnchor, constant: 16),
            favoriteButton.trailingAnchor.constraint(lessThanOrEqualTo: heroRowView.trailingAnchor),
            favoriteButton.bottomAnchor.constraint(equalTo: heroRowView.bottomAnchor),
            favoriteButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            favoriteButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 124),

            tabBarView.topAnchor.constraint(equalTo: heroRowView.bottomAnchor, constant: 18),
            tabBarView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            tabBarView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            tabContentStackView.topAnchor.constraint(equalTo: tabBarView.bottomAnchor, constant: 18),
            tabContentStackView.leadingAnchor.constraint(
                equalTo: contentView.leadingAnchor,
                constant: Self.horizontalInset
            ),
            tabContentStackView.trailingAnchor.constraint(
                equalTo: contentView.trailingAnchor,
                constant: -Self.horizontalInset
            ),
            contentBottom,

            watchButtonShadowContainer.trailingAnchor.constraint(
                equalTo: safeGuide.trailingAnchor,
                constant: -Self.horizontalInset
            ),
            watchButtonShadowContainer.bottomAnchor.constraint(
                equalTo: safeGuide.bottomAnchor,
                constant: -Self.horizontalInset
            ),

            watchButtonBackingView.topAnchor.constraint(equalTo: watchButtonShadowContainer.topAnchor),
            watchButtonBackingView.leadingAnchor.constraint(equalTo: watchButtonShadowContainer.leadingAnchor),
            watchButtonBackingView.trailingAnchor.constraint(equalTo: watchButtonShadowContainer.trailingAnchor),
            watchButtonBackingView.bottomAnchor.constraint(equalTo: watchButtonShadowContainer.bottomAnchor),

            watchButton.topAnchor.constraint(equalTo: watchButtonBackingView.topAnchor),
            watchButton.leadingAnchor.constraint(equalTo: watchButtonBackingView.leadingAnchor),
            watchButton.trailingAnchor.constraint(equalTo: watchButtonBackingView.trailingAnchor),
            watchButton.bottomAnchor.constraint(equalTo: watchButtonBackingView.bottomAnchor),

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
        headerTopConstraint?.constant = topInset + 4
        contentBottomConstraint?.constant = -(bottomInset + Self.fabBottomClearance)
        scrollView.verticalScrollIndicatorInsets = UIEdgeInsets(
            top: topInset,
            left: 0,
            bottom: bottomInset,
            right: 0
        )
    }

    private func updateFloatingButtonShadowAppearance() {
        watchButtonShadowContainer.layer.shadowOpacity = traitCollection.userInterfaceStyle == .dark ? 0.38 : 0.16
    }

    private func updateFloatingButtonShadowPath() {
        let bounds = watchButtonShadowContainer.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        watchButtonShadowContainer.layer.shadowPath = UIBezierPath(
            roundedRect: bounds,
            cornerRadius: Self.fabCornerRadius
        ).cgPath
    }

    // MARK: - Data Loading & Rendering

    private func applyInitialPreviewIfAvailable() {
        guard let preview else {
            scrollView.isHidden = true
            watchButtonShadowContainer.isHidden = true
            return
        }

        scrollView.isHidden = false
        watchButtonShadowContainer.isHidden = false

        let trimmedTitle = preview.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        currentTitle = (trimmedTitle?.isEmpty == false) ? trimmedTitle : nil
        titleLabel.text = currentTitle ?? ""

        configureMetadata(
            airDate: preview.airDate,
            ratingScore: preview.ratingScore,
            ratingTotal: preview.ratingTotal,
            rank: preview.rank,
            isLoadingPlaceholder: true
        )

        if let coverURL = preview.coverURL {
            loadCover(from: coverURL)
        }

        overviewStackView.isHidden = true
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
            watchButtonShadowContainer.isHidden = true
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
        watchButtonShadowContainer.isHidden = false

        currentTitle = detail.displayTitle
        titleLabel.text = detail.displayTitle

        configureMetadata(
            airDate: detail.date,
            ratingScore: detail.rating.score,
            ratingTotal: detail.rating.total,
            rank: detail.rating.rank,
            isLoadingPlaceholder: false
        )

        if let coverURL = detail.preferredCoverURL {
            loadCover(from: coverURL)
        } else if currentCoverURL == nil {
            resetCoverToPlaceholder()
        }

        renderSummary(detail.summary)
        renderTags(detail.tags)
        updateVisibleTabContent(for: tabBarView.selectedTab)
        updateNavigationTitleForScrollOffset()
    }

    private func handleLoadFailure(_ error: Error) {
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
            watchButtonShadowContainer.isHidden = true
        }
    }

    private func configureMetadata(
        airDate: String?,
        ratingScore: Double?,
        ratingTotal: Int?,
        rank: Int?,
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

        if let rank, rank > 0 {
            rankValueLabel.text = "#\(rank)"
            rankValueLabel.textColor = .tintColor
        } else {
            rankValueLabel.text = isLoadingPlaceholder ? "--" : "暂无"
            rankValueLabel.textColor = .tertiaryLabel
        }
    }

    private func renderSummary(_ rawSummary: String) {
        let normalized = rawSummary
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        normalizedSummary = normalized
        isSummaryExpanded = false
        lastSummaryMeasuredWidth = 0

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
        switch tab {
        case .overview:
            placeholderTabView.isHidden = true
            if subject != nil {
                overviewStackView.isHidden = false
                inlineStateContainer.isHidden = true
                inlineActivityIndicator.stopAnimating()
                inlineErrorStackView.isHidden = true
            } else {
                overviewStackView.isHidden = true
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
            }
        case .comments, .characters, .relations, .staff:
            // TODO: Fetch and render comments, characters, relations, and staff endpoints once available.
            overviewStackView.isHidden = true
            inlineStateContainer.isHidden = true
            inlineActivityIndicator.stopAnimating()
            inlineErrorStackView.isHidden = true
            let iconConfig = UIImage.SymbolConfiguration(pointSize: 26, weight: .regular)
            placeholderIconView.image = UIImage(systemName: tab.placeholderIconName, withConfiguration: iconConfig)
            placeholderMessageLabel.text = tab.placeholderMessage
            placeholderTabView.isHidden = false
        }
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

    // MARK: - Actions

    @objc
    private func handleRetryTapped() {
        loadSubjectDetail()
    }

    @objc
    private func handleToggleSummaryTapped() {
        isSummaryExpanded.toggle()
        summaryLabel.numberOfLines = isSummaryExpanded ? 0 : Self.collapsedSummaryLineLimit
        setExpandSummaryButtonTitle(isSummaryExpanded ? "收起" : "加载更多")
        UIView.animate(
            withDuration: 0.22,
            delay: 0,
            options: [.curveEaseInOut, .allowUserInteraction]
        ) {
            self.view.layoutIfNeeded()
        }
    }

    @objc
    private func handleFavoriteTapped() {
        // TODO: Connect favorite/tracking action to BgmFavorite module when implemented.
        onFavoriteTapped?(subject)
    }

    @objc
    private func handleWatchTapped() {
        // TODO: Connect watch/source flow when playback or resource search is implemented.
        onWatchTapped?(subject)
    }

    @objc
    private func handleMoreTapped() {
        // TODO: Present more actions menu when implemented.
        onMoreTapped?(subject)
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
