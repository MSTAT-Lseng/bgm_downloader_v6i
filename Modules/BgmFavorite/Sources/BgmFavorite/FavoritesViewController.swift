// BgmFavorite
// Entry view controller for the favorites tab, displaying a filterable
// single-column list of locally stored favorites with asynchronous metadata loading.

#if canImport(UIKit)
import UIKit

/// Entry view controller for the Bangumi favorites tab.
public final class FavoritesViewController: UIViewController {
    /// Resolves display metadata (title, cover URL, etc.) for a given Bangumi subject ID.
    public typealias MetadataLoader = @Sendable (Int) async throws -> FavoriteSubjectMetadata

    private let store: FavoriteStore
    private let metadataLoader: MetadataLoader?
    private let imageLoader: FavoriteCoverImageLoader
    private let onSelectFavorite: ((FavoriteEntry, FavoriteSubjectMetadata?) -> Void)?
    private let onOpenDownloads: (() -> Void)?

    private var allEntries: [FavoriteEntry] = []
    private var filteredEntries: [FavoriteEntry] = []
    private var selectedFilter: FavoriteFilter = .all
    private var hasLoadedOnce = false

    private var metadataCache: [Int: FavoriteSubjectMetadata] = [:]
    private var failedMetadataIDs: Set<Int> = []
    private var metadataTasks: [Int: Task<Void, Never>] = [:]
    private var coverPrefetchTasks: [IndexPath: Task<Void, Never>] = [:]
    private var loadTask: Task<Void, Never>?

    private let filterBarView: FavoriteStatusFilterBarView = {
        let view = FavoriteStatusFilterBarView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private lazy var tableView: UITableView = {
        let view = UITableView(frame: .zero, style: .plain)
        view.backgroundColor = .systemBackground
        view.alwaysBounceVertical = true
        view.rowHeight = UITableView.automaticDimension
        view.estimatedRowHeight = 125
        view.separatorInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 0)
        view.dataSource = self
        view.prefetchDataSource = self
        view.delegate = self
        view.register(
            FavoriteSubjectCell.self,
            forCellReuseIdentifier: FavoriteSubjectCell.reuseIdentifier
        )
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let refreshControl = UIRefreshControl()

    private let activityIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.hidesWhenStopped = true
        indicator.translatesAutoresizingMaskIntoConstraints = false
        return indicator
    }()

    private let emptyIconView: UIImageView = {
        let config = UIImage.SymbolConfiguration(pointSize: 32, weight: .regular)
        let imageView = UIImageView(image: UIImage(systemName: "star", withConfiguration: config))
        imageView.tintColor = .tertiaryLabel
        imageView.contentMode = .scaleAspectFit
        return imageView
    }()

    private let emptyTitleLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 16, weight: .medium)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    private let emptySubtitleLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 13.5, weight: .regular)
        label.textColor = .tertiaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    private lazy var emptyStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [emptyIconView, emptyTitleLabel, emptySubtitleLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.isHidden = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private let errorLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 15)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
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
        store: FavoriteStore = FavoriteStore(),
        metadataLoader: MetadataLoader? = nil,
        onSelectFavorite: ((FavoriteEntry, FavoriteSubjectMetadata?) -> Void)? = nil,
        onOpenDownloads: (() -> Void)? = nil
    ) {
        self.store = store
        self.metadataLoader = metadataLoader
        self.imageLoader = .shared
        self.onSelectFavorite = onSelectFavorite
        self.onOpenDownloads = onOpenDownloads
        super.init(nibName: nil, bundle: nil)
        self.title = "收藏"
        self.navigationItem.backButtonDisplayMode = .minimal
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        loadTask?.cancel()
        metadataTasks.values.forEach { $0.cancel() }
        coverPrefetchTasks.values.forEach { $0.cancel() }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        if onOpenDownloads != nil {
            let downloadButton = UIBarButtonItem(
                image: UIImage(systemName: "arrow.down.circle"),
                style: .plain,
                target: self,
                action: #selector(handleDownloadsTapped)
            )
            downloadButton.accessibilityLabel = "缓存下载"
            navigationItem.rightBarButtonItem = downloadButton
        }
        setupViews()
        loadFavorites(isUserRefresh: false, showLoadingIndicator: true)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if hasLoadedOnce {
            loadFavorites(isUserRefresh: false, showLoadingIndicator: false)
        }
    }

    /// Reloads favorite records from the backing store.
    public func reloadFavorites() {
        guard isViewLoaded else { return }
        loadFavorites(isUserRefresh: false, showLoadingIndicator: false)
    }

    /// Pre-warms or updates cached subject display metadata for a subject ID.
    public func updateCachedMetadata(_ metadata: FavoriteSubjectMetadata, forSubjectID subjectID: Int) {
        metadataCache[subjectID] = metadata
        failedMetadataIDs.remove(subjectID)
        metadataTasks.removeValue(forKey: subjectID)?.cancel()
        if isViewLoaded {
            refreshVisibleRow(forSubjectID: subjectID)
        }
    }

    // MARK: - Setup

    private func setupViews() {
        refreshControl.addTarget(self, action: #selector(handlePullToRefresh), for: .valueChanged)
        tableView.refreshControl = refreshControl

        filterBarView.onSelectFilter = { [weak self] filter in
            self?.applyFilter(filter)
        }

        view.addSubview(filterBarView)
        view.addSubview(tableView)
        view.addSubview(activityIndicator)
        view.addSubview(emptyStackView)
        view.addSubview(errorStackView)

        NSLayoutConstraint.activate([
            filterBarView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            filterBarView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            filterBarView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            tableView.topAnchor.constraint(equalTo: filterBarView.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            activityIndicator.centerXAnchor.constraint(equalTo: tableView.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),

            emptyStackView.centerXAnchor.constraint(equalTo: tableView.centerXAnchor),
            emptyStackView.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
            emptyStackView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            emptyStackView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),

            errorStackView.centerXAnchor.constraint(equalTo: tableView.centerXAnchor),
            errorStackView.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
            errorStackView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            errorStackView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
    }

    // MARK: - Loading & Filtering

    private var currentDisplayScale: CGFloat {
        let scale = traitCollection.displayScale
        return scale > 0 ? scale : UIScreen.main.scale
    }

    private func cancelAllCoverPrefetches() {
        coverPrefetchTasks.values.forEach { $0.cancel() }
        coverPrefetchTasks.removeAll()
    }

    @objc
    private func handlePullToRefresh() {
        failedMetadataIDs.removeAll()
        loadFavorites(isUserRefresh: true, showLoadingIndicator: false)
    }

    @objc
    private func handleRetryTapped() {
        failedMetadataIDs.removeAll()
        loadFavorites(isUserRefresh: false, showLoadingIndicator: true)
    }

    @objc
    private func handleDownloadsTapped() {
        onOpenDownloads?()
    }

    private func loadFavorites(isUserRefresh: Bool, showLoadingIndicator: Bool) {
        loadTask?.cancel()

        if showLoadingIndicator && !isUserRefresh && allEntries.isEmpty {
            activityIndicator.startAnimating()
        }
        errorStackView.isHidden = true

        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let entries = try await self.store.listFavorites()
                guard !Task.isCancelled else { return }

                BgmFavorite.logger.v("Loaded \(entries.count) favorites (isUserRefresh=\(isUserRefresh))")
                self.hasLoadedOnce = true
                self.allEntries = entries
                self.updateFilterCounts()
                self.rebuildFilteredEntries()
                self.activityIndicator.stopAnimating()
                self.refreshControl.endRefreshing()
                self.errorStackView.isHidden = true
            } catch {
                guard !Task.isCancelled else { return }
                BgmFavorite.logger.e("Failed to load favorites list", error: error)

                self.hasLoadedOnce = true
                self.activityIndicator.stopAnimating()
                self.refreshControl.endRefreshing()
                if self.allEntries.isEmpty {
                    let message = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.errorLabel.text = message.isEmpty ? "加载收藏失败，请稍后重试" : message
                    self.errorStackView.isHidden = false
                    self.emptyStackView.isHidden = true
                }
            }
        }
    }

    private func applyFilter(_ filter: FavoriteFilter) {
        selectedFilter = filter
        rebuildFilteredEntries()
        if !filteredEntries.isEmpty {
            tableView.setContentOffset(.zero, animated: false)
        }
    }

    private func updateFilterCounts() {
        var counts: [FavoriteFilter: Int] = [.all: allEntries.count]
        for entry in allEntries {
            counts[.status(entry.status), default: 0] += 1
        }
        filterBarView.updateCounts(counts)
    }

    private func rebuildFilteredEntries() {
        cancelAllCoverPrefetches()
        filteredEntries = selectedFilter.filter(allEntries)
        tableView.reloadData()
        updateEmptyState()
    }

    private func updateEmptyState() {
        guard errorStackView.isHidden else {
            emptyStackView.isHidden = true
            return
        }

        if allEntries.isEmpty {
            let config = UIImage.SymbolConfiguration(pointSize: 32, weight: .regular)
            emptyIconView.image = UIImage(systemName: "star", withConfiguration: config)
            emptyTitleLabel.text = "暂无收藏番剧"
            emptySubtitleLabel.text = "在番剧详情页点击收藏按钮即可添加到这里"
            emptySubtitleLabel.isHidden = false
            emptyStackView.isHidden = false
        } else if filteredEntries.isEmpty {
            let config = UIImage.SymbolConfiguration(pointSize: 30, weight: .regular)
            emptyIconView.image = UIImage(systemName: "tray", withConfiguration: config)
            emptyTitleLabel.text = "暂无「\(selectedFilter.displayName)」的番剧"
            emptySubtitleLabel.text = nil
            emptySubtitleLabel.isHidden = true
            emptyStackView.isHidden = false
        } else {
            emptyStackView.isHidden = true
        }
    }

    // MARK: - Asynchronous Metadata Resolution

    private func requestMetadataIfNeeded(for subjectID: Int) {
        guard let metadataLoader,
              metadataCache[subjectID] == nil,
              !failedMetadataIDs.contains(subjectID),
              metadataTasks[subjectID] == nil
        else {
            return
        }

        metadataTasks[subjectID] = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let metadata = try await metadataLoader(subjectID)
                guard !Task.isCancelled else { return }
                self.metadataCache[subjectID] = metadata
                self.metadataTasks.removeValue(forKey: subjectID)
                self.refreshVisibleRow(forSubjectID: subjectID)
            } catch {
                guard !Task.isCancelled else { return }
                BgmFavorite.logger.w("Failed to resolve metadata for favorited subject \(subjectID)", error: error)
                self.failedMetadataIDs.insert(subjectID)
                self.metadataTasks.removeValue(forKey: subjectID)
                self.refreshVisibleRow(forSubjectID: subjectID)
            }
        }
    }

    private func refreshVisibleRow(forSubjectID subjectID: Int) {
        guard tableView.window != nil else { return }
        guard let row = filteredEntries.firstIndex(where: { $0.subjectID == subjectID }) else {
            return
        }
        let indexPath = IndexPath(row: row, section: 0)
        guard let cell = tableView.cellForRow(at: indexPath) as? FavoriteSubjectCell else {
            return
        }
        let entry = filteredEntries[row]
        cell.configure(
            entry: entry,
            metadata: metadataCache[subjectID],
            isLoadingMetadata: metadataTasks[subjectID] != nil,
            imageLoader: imageLoader,
            displayScale: currentDisplayScale
        )
        UIView.performWithoutAnimation {
            tableView.beginUpdates()
            tableView.endUpdates()
        }
    }
}

extension FavoritesViewController: UITableViewDataSource {
    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        filteredEntries.count
    }

    public func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: FavoriteSubjectCell.reuseIdentifier,
            for: indexPath
        ) as? FavoriteSubjectCell else {
            return UITableViewCell()
        }

        let entry = filteredEntries[indexPath.row]
        requestMetadataIfNeeded(for: entry.subjectID)

        cell.configure(
            entry: entry,
            metadata: metadataCache[entry.subjectID],
            isLoadingMetadata: metadataTasks[entry.subjectID] != nil,
            imageLoader: imageLoader,
            displayScale: currentDisplayScale
        )
        return cell
    }
}

extension FavoritesViewController: UITableViewDataSourcePrefetching {
    public func tableView(_ tableView: UITableView, prefetchRowsAt indexPaths: [IndexPath]) {
        let scale = currentDisplayScale
        let targetSize = FavoriteSubjectCell.coverTargetSize

        for indexPath in indexPaths {
            guard indexPath.row < filteredEntries.count else { continue }
            let subjectID = filteredEntries[indexPath.row].subjectID
            requestMetadataIfNeeded(for: subjectID)

            guard coverPrefetchTasks[indexPath] == nil,
                  let coverURL = metadataCache[subjectID]?.coverURL
            else {
                continue
            }

            if imageLoader.cachedImage(for: coverURL, targetSize: targetSize, scale: scale) != nil {
                continue
            }

            coverPrefetchTasks[indexPath] = Task { @MainActor [weak self] in
                guard let self else { return }
                _ = await self.imageLoader.loadImage(
                    from: coverURL,
                    targetSize: targetSize,
                    scale: scale,
                    priority: .utility
                )
                guard !Task.isCancelled else { return }
                self.coverPrefetchTasks.removeValue(forKey: indexPath)
            }
        }
    }

    public func tableView(_ tableView: UITableView, cancelPrefetchingForRowsAt indexPaths: [IndexPath]) {
        for indexPath in indexPaths {
            coverPrefetchTasks.removeValue(forKey: indexPath)?.cancel()
        }
    }
}

extension FavoritesViewController: UITableViewDelegate {
    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.row < filteredEntries.count else { return }
        let entry = filteredEntries[indexPath.row]
        onSelectFavorite?(entry, metadataCache[entry.subjectID])
    }
}
#endif
