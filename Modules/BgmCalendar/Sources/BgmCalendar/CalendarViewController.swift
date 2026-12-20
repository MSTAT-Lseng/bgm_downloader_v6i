// BgmCalendar
// Main view controller for the calendar tab, displaying weekly broadcast cards
// ordered starting from the current system weekday.

#if canImport(UIKit)
import UIKit

/// Entry view controller for the Bangumi calendar tab.
public final class CalendarViewController: UIViewController {
    private static let columnCount: CGFloat = 3
    private static let horizontalInset: CGFloat = 12
    private static let interItemSpacing: CGFloat = 8
    private static let lineSpacing: CGFloat = 10
    private static let headerHeight: CGFloat = 44

    private let client: CalendarClient
    private let imageLoader: CalendarImageLoader
    private let calendar: Calendar
    private let dateProvider: () -> Date
    private let onSelectSubject: ((CalendarSubject) -> Void)?
    private let onSearchKeyword: ((String) -> Void)?

    private var days: [CalendarDay] = []
    private var displayedDays: [CalendarDay] = []
    private var searchKeyword = ""
    private var lastSubmittedKeyword = ""
    private var lastSubmittedDate = Date.distantPast
    private var pendingSearchKeyword: String?
    private var pendingFlushTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var prefetchTasks: [IndexPath: Task<Void, Never>] = [:]
    private var lastLayoutWidth: CGFloat = 0
    private var coverTargetSize: CGSize = .zero

    private let flowLayout: UICollectionViewFlowLayout = {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.sectionInsetReference = .fromSafeArea
        layout.minimumInteritemSpacing = CalendarViewController.interItemSpacing
        layout.minimumLineSpacing = CalendarViewController.lineSpacing
        layout.sectionInset = UIEdgeInsets(
            top: 8,
            left: CalendarViewController.horizontalInset,
            bottom: 16,
            right: CalendarViewController.horizontalInset
        )
        return layout
    }()

    private lazy var collectionView: UICollectionView = {
        let view = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
        view.backgroundColor = .systemBackground
        view.alwaysBounceVertical = true
        view.dataSource = self
        view.prefetchDataSource = self
        view.delegate = self
        view.register(
            CalendarSubjectCell.self,
            forCellWithReuseIdentifier: CalendarSubjectCell.reuseIdentifier
        )
        view.register(
            CalendarWeekdayHeaderView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: CalendarWeekdayHeaderView.reuseIdentifier
        )
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let refreshControl = UIRefreshControl()

    private lazy var searchController: UISearchController = {
        let controller = UISearchController(searchResultsController: nil)
        controller.obscuresBackgroundDuringPresentation = false
        controller.searchBar.placeholder = "搜索番剧名称"
        controller.searchBar.delegate = self
        controller.searchResultsUpdater = self
        controller.delegate = self
        let textField = controller.searchBar.searchTextField
        textField.returnKeyType = .search
        textField.enablesReturnKeyAutomatically = true
        // Third-party input methods often commit the composed text instead of sending
        // the return action, so the return key is also observed as a control event.
        textField.addTarget(
            self,
            action: #selector(handleSearchFieldReturnKey(_:)),
            for: .editingDidEndOnExit
        )
        textField.inputAccessoryView = makeSearchAccessoryToolbar()
        return controller
    }()

    private lazy var searchBarButtonItem: UIBarButtonItem = {
        let item = UIBarButtonItem(
            image: UIImage(systemName: "magnifyingglass"),
            style: .plain,
            target: self,
            action: #selector(handleSearchButtonTapped)
        )
        item.accessibilityLabel = "搜索番剧"
        return item
    }()

    private let activityIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.hidesWhenStopped = true
        indicator.translatesAutoresizingMaskIntoConstraints = false
        return indicator
    }()

    private let emptyLabel: UILabel = {
        let label = UILabel()
        label.text = "暂无放送数据"
        label.font = .systemFont(ofSize: 15)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.isHidden = true
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private let errorLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 15)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    private let searchHintLabel: UILabel = {
        let label = UILabel()
        label.text = "日历中没有，需要回车搜索详细的番剧"
        label.font = .systemFont(ofSize: 15)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        label.isHidden = true
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private lazy var retryButton: UIButton = {
        var config = UIButton.Configuration.filled()
        config.title = "重试"
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20)
        let button = UIButton(configuration: config)
        button.addTarget(self, action: #selector(handleRetryTapped), for: .touchUpInside)
        return button
    }()

    private lazy var errorStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [errorLabel, retryButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.isHidden = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    public init(
        client: CalendarClient = CalendarClient(),
        calendar: Calendar = .current,
        dateProvider: @escaping () -> Date = Date.init,
        onSelectSubject: ((CalendarSubject) -> Void)? = nil,
        onSearchKeyword: ((String) -> Void)? = nil
    ) {
        self.client = client
        self.imageLoader = .shared
        self.calendar = calendar
        self.dateProvider = dateProvider
        self.onSelectSubject = onSelectSubject
        self.onSearchKeyword = onSearchKeyword
        super.init(nibName: nil, bundle: nil)
        self.title = "日历"
        self.navigationItem.backButtonDisplayMode = .minimal
        self.navigationItem.rightBarButtonItem = searchBarButtonItem
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        loadTask?.cancel()
        pendingFlushTask?.cancel()
        prefetchTasks.values.forEach { $0.cancel() }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        setupViews()
        loadCalendar(isUserRefresh: false)
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateLayoutSizesIfNeeded()
    }

    private func setupViews() {
        refreshControl.addTarget(self, action: #selector(handlePullToRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        view.addSubview(collectionView)
        view.addSubview(activityIndicator)
        view.addSubview(emptyLabel)
        view.addSubview(searchHintLabel)
        view.addSubview(errorStackView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            activityIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),

            searchHintLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            searchHintLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            searchHintLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            searchHintLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),

            errorStackView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            errorStackView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            errorStackView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            errorStackView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
    }

    private func updateLayoutSizesIfNeeded() {
        let safeWidth = collectionView.safeAreaLayoutGuide.layoutFrame.width
        let width = safeWidth > 0 ? safeWidth : collectionView.bounds.width
        guard width > 0, width != lastLayoutWidth else { return }
        lastLayoutWidth = width

        let totalHorizontalPadding = Self.horizontalInset * 2
            + Self.interItemSpacing * (Self.columnCount - 1)
        let itemWidth = floor((width - totalHorizontalPadding) / Self.columnCount)
        let itemHeight = CalendarSubjectCell.cardHeight(forWidth: itemWidth)
        coverTargetSize = CGSize(
            width: itemWidth,
            height: ceil(itemWidth * CalendarSubjectCell.coverAspectRatio)
        )

        flowLayout.itemSize = CGSize(width: itemWidth, height: itemHeight)
        flowLayout.headerReferenceSize = CGSize(width: width, height: Self.headerHeight)
        flowLayout.invalidateLayout()
    }

    private var currentDisplayScale: CGFloat {
        let scale = traitCollection.displayScale
        return scale > 0 ? scale : UIScreen.main.scale
    }

    private func cancelAllPrefetches() {
        prefetchTasks.values.forEach { $0.cancel() }
        prefetchTasks.removeAll()
    }

    @objc
    private func handlePullToRefresh() {
        loadCalendar(isUserRefresh: true)
    }

    @objc
    private func handleRetryTapped() {
        loadCalendar(isUserRefresh: false)
    }

    @objc
    private func handleSearchButtonTapped() {
        if navigationItem.searchController === searchController {
            if searchController.isActive {
                hideSearchBar()
            } else {
                activateSearchBar()
            }
            return
        }
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        activateSearchBar()
    }

    private func activateSearchBar() {
        lastSubmittedKeyword = ""
        searchController.isActive = true
        DispatchQueue.main.async { [weak self] in
            self?.searchController.searchBar.becomeFirstResponder()
        }
    }

    private func hideSearchBar() {
        lastSubmittedKeyword = ""
        searchController.isActive = false
        navigationItem.searchController = nil
        guard !searchKeyword.isEmpty else { return }
        searchKeyword = ""
        applySearchFilter()
    }

    /// Toolbar shown above the keyboard, giving input methods that swallow the return
    /// key (they only commit the composed text) a way to submit the keyword.
    private func makeSearchAccessoryToolbar() -> UIToolbar {
        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 0, height: 44))
        toolbar.autoresizingMask = .flexibleWidth
        toolbar.items = [
            UIBarButtonItem(systemItem: .flexibleSpace),
            UIBarButtonItem(
                title: "搜索",
                style: .done,
                target: self,
                action: #selector(handleAccessorySearchTapped)
            ),
        ]
        toolbar.sizeToFit()
        return toolbar
    }

    @objc
    private func handleAccessorySearchTapped() {
        submitSearch(keyword: searchController.searchBar.text ?? "")
    }

    @objc
    private func handleSearchFieldReturnKey(_ textField: UITextField) {
        submitSearch(keyword: textField.text ?? "")
    }

    /// Single entry point for keyword submission, guarding against the same
    /// submission arriving twice (return action plus control event).
    private func submitSearch(keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed == lastSubmittedKeyword,
           Date().timeIntervalSince(lastSubmittedDate) < 1 {
            return
        }
        lastSubmittedKeyword = trimmed
        lastSubmittedDate = Date()

        BgmCalendar.logger.i("Submitting calendar search keyword \"\(trimmed)\"")
        // An active UISearchController presents itself modally over the navigation
        // controller. Pushing a new view controller while that presentation is still
        // up (or mid-dismissal) is silently dropped by UIKit, so the keyword is
        // handed to the host only after the overlay is gone.
        pendingSearchKeyword = trimmed
        searchController.searchBar.resignFirstResponder()
        searchController.isActive = false
        schedulePendingSearchFlush()
    }

    /// Polls until the search overlay has finished deactivating, then emits the
    /// pending keyword. A bounded retry keeps the submission from being lost if the
    /// dismissal delegate callback never arrives.
    private func schedulePendingSearchFlush() {
        pendingFlushTask?.cancel()
        pendingFlushTask = Task { @MainActor [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self, !Task.isCancelled, self.pendingSearchKeyword != nil else { return }
                if self.isSearchOverlayPresented { continue }
                self.flushPendingSearch()
                return
            }
            guard let self, !Task.isCancelled, self.pendingSearchKeyword != nil else { return }
            self.flushPendingSearch()
        }
    }

    private var isSearchOverlayPresented: Bool {
        if searchController.isActive { return true }
        // An active search controller is presented modally over the navigation
        // controller; the presentation is only gone once `presentedViewController`
        // is cleared at the end of the dismissal animation.
        return presentedViewController != nil
            || navigationController?.presentedViewController != nil
    }

    private func flushPendingSearch() {
        guard let keyword = pendingSearchKeyword else { return }
        pendingSearchKeyword = nil
        pendingFlushTask?.cancel()
        pendingFlushTask = nil
        BgmCalendar.logger.i("Forwarding search keyword \"\(keyword)\" to the host")
        onSearchKeyword?(keyword)
    }

    /// Applies the current keyword to the loaded calendar data and refreshes the list.
    private func applySearchFilter() {
        cancelAllPrefetches()
        displayedDays = Self.filteredDays(days, keyword: searchKeyword)
        collectionView.reloadData()
        updateOverlayVisibility()
    }

    private func updateOverlayVisibility() {
        let isSearching = !searchKeyword.isEmpty
        let hasLoadError = !errorStackView.isHidden
        searchHintLabel.isHidden = hasLoadError || !(isSearching && displayedDays.isEmpty)
        emptyLabel.isHidden = isSearching || !days.isEmpty
    }

    /// Returns the days whose subjects match `keyword`, dropping days without matches.
    /// An empty keyword returns `days` unchanged.
    private static func filteredDays(_ days: [CalendarDay], keyword: String) -> [CalendarDay] {
        guard !keyword.isEmpty else { return days }
        return days.compactMap { day in
            let items = day.items.filter { subject in
                subject.displayTitle.localizedCaseInsensitiveContains(keyword)
                    || subject.name.localizedCaseInsensitiveContains(keyword)
            }
            guard !items.isEmpty else { return nil }
            return CalendarDay(weekday: day.weekday, items: items)
        }
    }

    private func loadCalendar(isUserRefresh: Bool) {
        BgmCalendar.logger.v("Loading calendar (isUserRefresh=\(isUserRefresh))")
        loadTask?.cancel()

        if !isUserRefresh && days.isEmpty {
            activityIndicator.startAnimating()
        }
        errorStackView.isHidden = true
        emptyLabel.isHidden = true
        searchHintLabel.isHidden = true

        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let fetched = try await self.client.fetchCalendar()
                guard !Task.isCancelled else { return }

                let ordered = CalendarOrdering.orderedDays(
                    fetched,
                    startingFrom: self.dateProvider(),
                    calendar: self.calendar
                )
                self.cancelAllPrefetches()
                self.days = ordered
                self.applySearchFilter()
                self.activityIndicator.stopAnimating()
                self.refreshControl.endRefreshing()
                self.errorStackView.isHidden = true
            } catch {
                guard !Task.isCancelled else { return }
                BgmCalendar.logger.e("CalendarViewController failed to load calendar", error: error)

                self.activityIndicator.stopAnimating()
                self.refreshControl.endRefreshing()
                if self.days.isEmpty {
                    self.emptyLabel.isHidden = true
                    self.searchHintLabel.isHidden = true
                    let message = error.localizedDescription
                    self.errorLabel.text = message.isEmpty ? "加载失败，请稍后重试" : message
                    self.errorStackView.isHidden = false
                }
            }
        }
    }
}

extension CalendarViewController: UICollectionViewDataSource {
    public func numberOfSections(in collectionView: UICollectionView) -> Int {
        displayedDays.count
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        numberOfItemsInSection section: Int
    ) -> Int {
        displayedDays[section].items.count
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: CalendarSubjectCell.reuseIdentifier,
            for: indexPath
        ) as? CalendarSubjectCell else {
            return UICollectionViewCell()
        }
        let subject = displayedDays[indexPath.section].items[indexPath.item]
        cell.configure(
            with: subject,
            imageLoader: imageLoader,
            targetSize: coverTargetSize,
            displayScale: currentDisplayScale
        )
        return cell
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        guard kind == UICollectionView.elementKindSectionHeader,
              let header = collectionView.dequeueReusableSupplementaryView(
                  ofKind: kind,
                  withReuseIdentifier: CalendarWeekdayHeaderView.reuseIdentifier,
                  for: indexPath
              ) as? CalendarWeekdayHeaderView
        else {
            return UICollectionReusableView()
        }
        header.configure(title: displayedDays[indexPath.section].weekday.displayTitle)
        return header
    }
}

extension CalendarViewController: UICollectionViewDataSourcePrefetching {
    public func collectionView(
        _ collectionView: UICollectionView,
        prefetchItemsAt indexPaths: [IndexPath]
    ) {
        let targetSize = coverTargetSize
        let scale = currentDisplayScale

        for indexPath in indexPaths {
            guard prefetchTasks[indexPath] == nil,
                  indexPath.section < displayedDays.count,
                  indexPath.item < displayedDays[indexPath.section].items.count,
                  let url = displayedDays[indexPath.section].items[indexPath.item].preferredCoverURL
            else {
                continue
            }

            if imageLoader.cachedImage(for: url, targetSize: targetSize, scale: scale) != nil {
                continue
            }

            prefetchTasks[indexPath] = Task { @MainActor [weak self] in
                guard let self else { return }
                _ = await self.imageLoader.loadImage(
                    from: url,
                    targetSize: targetSize,
                    scale: scale,
                    priority: .utility
                )
                guard !Task.isCancelled else { return }
                self.prefetchTasks.removeValue(forKey: indexPath)
            }
        }
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        cancelPrefetchingForItemsAt indexPaths: [IndexPath]
    ) {
        for indexPath in indexPaths {
            prefetchTasks.removeValue(forKey: indexPath)?.cancel()
        }
    }
}

extension CalendarViewController: UICollectionViewDelegate {
    public func collectionView(
        _ collectionView: UICollectionView,
        didSelectItemAt indexPath: IndexPath
    ) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard indexPath.section < displayedDays.count,
              indexPath.item < displayedDays[indexPath.section].items.count
        else {
            return
        }
        onSelectSubject?(displayedDays[indexPath.section].items[indexPath.item])
    }
}

extension CalendarViewController: UISearchResultsUpdating {
    public func updateSearchResults(for searchController: UISearchController) {
        let rawText = searchController.searchBar.text ?? ""
        // Some third-party input methods insert a line break instead of sending the
        // return action; treat it as a submission.
        if rawText.contains("\n") || rawText.contains("\r") {
            let cleaned = rawText
                .replacingOccurrences(of: "\n", with: "")
                .replacingOccurrences(of: "\r", with: "")
            searchController.searchBar.text = cleaned
            let keyword = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !keyword.isEmpty else { return }
            if keyword != searchKeyword {
                searchKeyword = keyword
                applySearchFilter()
            }
            DispatchQueue.main.async { [weak self] in
                self?.submitSearch(keyword: keyword)
            }
            return
        }

        let keyword = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard keyword != searchKeyword else { return }
        searchKeyword = keyword
        applySearchFilter()
    }
}

extension CalendarViewController: UISearchBarDelegate {
    public func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        submitSearch(keyword: searchBar.text ?? "")
    }

    public func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        hideSearchBar()
    }
}

extension CalendarViewController: UISearchControllerDelegate {
    public func didDismissSearchController(_ searchController: UISearchController) {
        flushPendingSearch()
    }
}
#endif
