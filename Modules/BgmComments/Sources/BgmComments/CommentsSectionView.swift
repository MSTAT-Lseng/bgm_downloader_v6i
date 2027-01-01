// BgmComments
// Embeddable comments (吐槽) panel: ONE vertical stack, no nested scroll views.
// Filter chips, comment cards and status/controls are all arranged in the same
// stack and grow naturally; the host page's scroll view scrolls the whole thing.

#if canImport(UIKit)
import UIKit

/// Embeddable panel that lists a subject's 吐槽 with status filtering and paging.
///
/// The panel is a single vertical stack: filter chips at the top, comment cards
/// in the middle, and a status/controls footer at the bottom. There is no table
/// view, no inner scroll view and no pinned footer — the panel sizes itself to
/// its content and scrolls as one integrated whole with the host page.
public final class CommentsSectionView: UIView {
    // MARK: - Public API

    /// Called when the user taps a commenter's name, with the profile URL.
    public var onOpenUserProfile: ((URL) -> Void)?

    /// Call after the host scrolls or lays out its visible comments panel.
    public func loadMoreIfNeeded(in scrollView: UIScrollView) {
        guard case .loaded = state,
              !comments.isEmpty,
              currentPage < totalPages,
              window != nil,
              !isHidden,
              isDescendant(of: scrollView),
              bounds.height > 0,
              scrollView.bounds.height > 0 else { return }

        let panelFrame = convert(bounds, to: scrollView)
        let visibleTop = scrollView.bounds.minY + scrollView.adjustedContentInset.top
        let visibleBottom = scrollView.bounds.maxY - scrollView.adjustedContentInset.bottom
        guard panelFrame.maxY >= visibleTop,
              panelFrame.minY <= visibleBottom,
              panelFrame.maxY <= visibleBottom + 80 else { return }

        load(reset: false)
    }

    // MARK: - State

    private let subjectID: Int
    private let client: CommentsClient
    private let now: () -> Date

    private var comments: [BangumiComment] = []
    private var filter: CommentInterestType = .all
    private var currentPage = 1
    private var totalPages = 1
    private var state: LoadState = .idle
    private var loadTask: Task<Void, Never>?
    private var lastKnownWidth: CGFloat = 0
    private var didLoad = false

    private enum LoadState {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    // MARK: - UI (one flat stack)

    /// The single vertical stack holding chips + cards + footer.
    private lazy var contentStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [
            filterStackView,
            cardsStackView,
            footerStackView,
        ])
        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private lazy var filterStackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.distribution = .fillEqually
        stack.spacing = 4
        stack.layoutMargins = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        stack.isLayoutMarginsRelativeArrangement = true
        return stack
    }()

    private lazy var cardsStackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 0
        return stack
    }()

    private let activityIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.hidesWhenStopped = true
        return indicator
    }()

    private let statusLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 13)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    private lazy var retryButton: UIButton = {
        let button = UIButton(type: .system)
        button.setTitle("重试", for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
        button.addTarget(self, action: #selector(handleRetry), for: .touchUpInside)
        return button
    }()

    private lazy var footerStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [
            activityIndicator,
            statusLabel,
            retryButton,
        ])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.layoutMargins = UIEdgeInsets(top: 10, left: 16, bottom: 16, right: 16)
        stack.isLayoutMarginsRelativeArrangement = true
        return stack
    }()

    // MARK: - Init

    public init(
        subjectID: Int,
        client: CommentsClient = CommentsClient(),
        now: @escaping () -> Date = Date.init
    ) {
        self.subjectID = subjectID
        self.client = client
        self.now = now
        super.init(frame: .zero)
        setupViews()
        setupFilters()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The panel derives its height from its content at the current width.
    public override var intrinsicContentSize: CGSize {
        let width = bounds.width > 0 ? bounds.width : 375
        let fitting = contentStackView.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.noIntrinsicMetric),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .defaultLow
        )
        return CGSize(width: UIView.noIntrinsicMetric, height: fitting.height)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        // Re-measure only when the width actually changes; invalidating on every
        // layout pass would loop (height change -> layout -> invalidate).
        if abs(bounds.width - lastKnownWidth) > 0.5 {
            lastKnownWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        updateFilterButtons()
        // Load once when the panel first joins a window (i.e. when the 吐槽 tab
        // is installed into the visible host view hierarchy).
        if !didLoad {
            didLoad = true
            load(reset: true)
        }
    }

    public override func tintColorDidChange() {
        super.tintColorDidChange()
        updateFilterButtons()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) else {
            return
        }
        updateFilterButtons()
    }

    // MARK: - Setup

    private func setupViews() {
        backgroundColor = .clear
        addSubview(contentStackView)
        NSLayoutConstraint.activate([
            contentStackView.topAnchor.constraint(equalTo: topAnchor),
            contentStackView.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentStackView.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentStackView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    private func setupFilters() {
        for type in CommentInterestType.allCases {
            let button = UIButton(type: .system)
            button.setTitle(type.displayName, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
            button.tag = type.filterIndex
            button.addTarget(self, action: #selector(handleFilterTapped(_:)), for: .touchUpInside)
            filterStackView.addArrangedSubview(button)
        }
        updateFilterButtons()
    }

    private func updateFilterButtons() {
        let accent = (tintColor ?? .tintColor).resolvedColor(with: traitCollection)
        for button in filterStackView.arrangedSubviews.compactMap({ $0 as? UIButton }) {
            let selected = button.tag == filter.filterIndex
            button.tintColor = selected ? accent : .secondaryLabel
            button.backgroundColor = selected ? accent.withAlphaComponent(0.14) : .clear
            button.layer.cornerRadius = 10
        }
    }

    // MARK: - Actions

    @objc
    private func handleRetry() {
        guard case .failed = state else { return }
        load(reset: comments.isEmpty)
    }

    @objc
    private func handleFilterTapped(_ sender: UIButton) {
        guard let type = CommentInterestType(filterIndex: sender.tag), type != filter else { return }
        BgmComments.logger.v("Switched comment filter for subject \(subjectID) to \(type.rawValue)")
        filter = type
        updateFilterButtons()
        load(reset: true)
    }

    // MARK: - Loading

    private func load(reset: Bool) {
        if !reset {
            guard currentPage < totalPages else { return }
            if case .loading = state { return }
        }
        loadTask?.cancel()
        if reset {
            comments.removeAll()
            currentPage = 1
            totalPages = 1
            renderCards()
        }

        let targetPage = reset ? 1 : currentPage + 1
        state = .loading
        updateFooter()

        let client = self.client
        let subjectID = self.subjectID
        let filter = self.filter
        let now = self.now

        loadTask = Task { @MainActor [weak self] in
            do {
                let result = try await client.fetchPage(
                    subjectID: subjectID,
                    page: targetPage,
                    interestType: filter,
                    now: now()
                )
                guard let self, !Task.isCancelled else { return }

                if reset {
                    self.comments = result.comments
                } else {
                    self.comments.append(contentsOf: result.comments)
                }
                self.currentPage = result.pageInfo.page
                self.totalPages = result.pageInfo.totalPages
                self.state = .loaded
                self.applyLoadedState()
            } catch {
                guard let self, !Task.isCancelled else { return }
                BgmComments.logger.e("Failed to load comments for subject \(subjectID) page \(targetPage)", error: error)
                self.state = .failed(error.localizedDescription)
                self.applyFailedState()
            }
        }
    }

    private func applyLoadedState() {
        activityIndicator.stopAnimating()
        renderCards()
        updateFooter()
        invalidateIntrinsicContentSize()
    }

    private func applyFailedState() {
        activityIndicator.stopAnimating()
        updateFooter()
        invalidateIntrinsicContentSize()
    }

    private func renderCards() {
        for view in cardsStackView.arrangedSubviews {
            cardsStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for comment in comments {
            let card = CommentCardView()
            card.configure(with: comment, onOpenUserProfile: { [weak self] url in
                self?.onOpenUserProfile?(url)
            })
            cardsStackView.addArrangedSubview(card)
        }
        invalidateIntrinsicContentSize()
    }

    private func updateFooter() {
        switch state {
        case .idle:
            statusLabel.text = nil
            retryButton.isHidden = true
            activityIndicator.stopAnimating()
        case .loading:
            statusLabel.text = comments.isEmpty ? "加载中…" : nil
            retryButton.isHidden = true
            activityIndicator.startAnimating()
        case .loaded:
            activityIndicator.stopAnimating()
            if comments.isEmpty {
                statusLabel.text = "暂无吐槽"
            } else if currentPage >= totalPages {
                statusLabel.text = "没有更多了"
            } else {
                statusLabel.text = nil
            }
            retryButton.isHidden = true
        case .failed(let message):
            activityIndicator.stopAnimating()
            statusLabel.text = "加载失败：\(message)"
            retryButton.isHidden = false
        }
        footerStackView.isHidden = statusLabel.text == nil
            && retryButton.isHidden
            && !activityIndicator.isAnimating
        invalidateIntrinsicContentSize()
    }
}

// MARK: - Filter helpers

private extension CommentInterestType {
    var filterIndex: Int {
        switch self {
        case .all: return 0
        case .wishes: return 1
        case .collections: return 2
        case .doings: return 3
        case .onHold: return 4
        case .dropped: return 5
        }
    }

    init?(filterIndex: Int) {
        switch filterIndex {
        case 0: self = .all
        case 1: self = .wishes
        case 2: self = .collections
        case 3: self = .doings
        case 4: self = .onHold
        case 5: self = .dropped
        default: return nil
        }
    }
}
#endif
