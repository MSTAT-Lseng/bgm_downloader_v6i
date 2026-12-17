// BgmLogger
// Log viewer controller opened from Settings: level/module filters, keyword search,
// single-entry inspection, log file export, and log clearing.

#if canImport(UIKit)
import UIKit

/// Interactive viewer for locally persisted application logs.
public final class LogViewerViewController: UIViewController {
    private let store: LogFileStore

    private static let pageSize = 100
    private var snapshot: LogReadSnapshot?
    private var filteredEntries: [LogEntry] = []
    private var availableModules: [String] = []
    private var totalDiskBytes: Int64 = 0
    private var nextOffset: Int? = 0
    private var isLoading = false
    private var loadGeneration = UUID()
    private var pendingPage: PendingPage?
    private var retentionRefreshPending = false

    private struct PendingPage {
        let snapshot: LogReadSnapshot
        let page: LogReadSnapshot.Page
        let selectedModule: String?
    }

    private var selectedLevel: LogLevel? // `nil` means all levels
    private var selectedModule: String?  // `nil` means all modules
    private var searchKeyword: String = ""
    private var loadTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private var isExporting = false

    private var levelButtons: [UIButton] = []

    private lazy var searchController: UISearchController = {
        let controller = UISearchController(searchResultsController: nil)
        controller.obscuresBackgroundDuringPresentation = false
        controller.searchBar.placeholder = "搜索日志内容、模块或文件名"
        controller.searchResultsUpdater = self
        return controller
    }()

    private lazy var exportBarButtonItem: UIBarButtonItem = {
        let item = UIBarButtonItem(
            image: UIImage(systemName: "square.and.arrow.up"),
            style: .plain,
            target: self,
            action: #selector(handleExportTapped)
        )
        item.accessibilityLabel = "导出日志"
        return item
    }()

    private lazy var clearBarButtonItem: UIBarButtonItem = {
        let item = UIBarButtonItem(
            image: UIImage(systemName: "trash"),
            style: .plain,
            target: self,
            action: #selector(handleClearTapped)
        )
        item.accessibilityLabel = "清空日志"
        return item
    }()

    private let filterContainerView: UIView = {
        let view = UIView()
        view.backgroundColor = .secondarySystemBackground
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let levelScrollView: UIScrollView = {
        let view = UIScrollView()
        view.showsHorizontalScrollIndicator = false
        view.showsVerticalScrollIndicator = false
        view.alwaysBounceVertical = false
        view.alwaysBounceHorizontal = false
        view.contentInsetAdjustmentBehavior = .never
        view.automaticallyAdjustsScrollIndicatorInsets = false
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let levelStackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private lazy var moduleFilterButton: UIButton = {
        var config = UIButton.Configuration.tinted()
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 10)
        config.image = UIImage(
            systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        )
        config.imagePlacement = .trailing
        config.imagePadding = 4
        var attrs = AttributeContainer()
        attrs.font = UIFont.systemFont(ofSize: 12.5, weight: .medium)
        config.attributedTitle = AttributedString("全部模块", attributes: attrs)

        let button = UIButton(configuration: config)
        button.showsMenuAsPrimaryAction = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()

    private let summaryLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .caption1)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private let filterSeparatorView: UIView = {
        let view = UIView()
        view.backgroundColor = .separator
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private lazy var tableView: UITableView = {
        let view = UITableView(frame: .zero, style: .plain)
        view.backgroundColor = .systemBackground
        view.rowHeight = UITableView.automaticDimension
        view.estimatedRowHeight = 84
        // Cells draw only a bottom separator, avoiding the table's extra top rule.
        view.separatorStyle = .none
        view.keyboardDismissMode = .onDrag
        view.dataSource = self
        view.delegate = self
        view.register(LogEntryCell.self, forCellReuseIdentifier: LogEntryCell.reuseIdentifier)
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let loadingIndicator = UIActivityIndicatorView(style: .medium)

    private lazy var loadingFooter: UIView = {
        let footer = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: 44))
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        loadingIndicator.accessibilityLabel = "正在加载更多日志"
        footer.addSubview(loadingIndicator)
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: footer.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
        ])
        return footer
    }()

    private let emptyLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    public init(store: LogFileStore = .shared) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
        self.title = "运行日志"
        self.hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        loadTask?.cancel()
        exportTask?.cancel()
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        configureNavigationBarAppearance()
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        navigationItem.rightBarButtonItems = [exportBarButtonItem, clearBarButtonItem]
        definesPresentationContext = true

        setupTableView()
        setupFilterBar()
        setContentScrollView(tableView, for: .top)
        rebuildModuleFilterMenu()
        updateBarButtonStates()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRetentionPruned(_:)),
            name: LogFileStore.didPruneNotification,
            object: store
        )
        reloadLogs()
    }

    @objc private func handleRetentionPruned(_ notification: Notification) {
        retentionRefreshPending = true
        applyPendingPageIfIdle()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        applyPendingPageIfIdle()
    }

    // MARK: - Setup

    private func configureNavigationBarAppearance() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = .secondarySystemBackground
        appearance.shadowColor = .clear

        navigationItem.standardAppearance = appearance
        navigationItem.scrollEdgeAppearance = appearance
        navigationItem.compactAppearance = appearance
        navigationItem.compactScrollEdgeAppearance = appearance
    }

    private func setupFilterBar() {
        let allButton = makeLevelChip(title: "全部", tag: -1)
        levelStackView.addArrangedSubview(allButton)
        levelButtons.append(allButton)

        for level in LogLevel.allCases {
            let chip = makeLevelChip(title: level.shortCode, tag: level.rawValue)
            levelStackView.addArrangedSubview(chip)
            levelButtons.append(chip)
        }
        updateLevelChipStyles()

        levelScrollView.addSubview(levelStackView)

        let topRow = UIStackView(arrangedSubviews: [levelScrollView, moduleFilterButton])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 8
        topRow.translatesAutoresizingMaskIntoConstraints = false

        filterContainerView.addSubview(topRow)
        filterContainerView.addSubview(summaryLabel)
        filterContainerView.addSubview(filterSeparatorView)
        view.addSubview(filterContainerView)

        NSLayoutConstraint.activate([
            levelStackView.topAnchor.constraint(equalTo: levelScrollView.contentLayoutGuide.topAnchor),
            levelStackView.leadingAnchor.constraint(equalTo: levelScrollView.contentLayoutGuide.leadingAnchor),
            levelStackView.trailingAnchor.constraint(equalTo: levelScrollView.contentLayoutGuide.trailingAnchor),
            levelStackView.bottomAnchor.constraint(equalTo: levelScrollView.contentLayoutGuide.bottomAnchor),
            levelStackView.heightAnchor.constraint(equalTo: levelScrollView.frameLayoutGuide.heightAnchor),
            levelScrollView.heightAnchor.constraint(equalToConstant: 32),

            filterContainerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            filterContainerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            filterContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            topRow.topAnchor.constraint(equalTo: filterContainerView.topAnchor, constant: 8),
            topRow.leadingAnchor.constraint(equalTo: filterContainerView.leadingAnchor, constant: 12),
            topRow.trailingAnchor.constraint(equalTo: filterContainerView.trailingAnchor, constant: -12),

            summaryLabel.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 6),
            summaryLabel.leadingAnchor.constraint(equalTo: filterContainerView.leadingAnchor, constant: 16),
            summaryLabel.trailingAnchor.constraint(equalTo: filterContainerView.trailingAnchor, constant: -16),
            summaryLabel.bottomAnchor.constraint(equalTo: filterSeparatorView.topAnchor, constant: -8),

            filterSeparatorView.leadingAnchor.constraint(equalTo: filterContainerView.leadingAnchor),
            filterSeparatorView.trailingAnchor.constraint(equalTo: filterContainerView.trailingAnchor),
            filterSeparatorView.bottomAnchor.constraint(equalTo: filterContainerView.bottomAnchor),
            filterSeparatorView.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale),

            tableView.topAnchor.constraint(equalTo: filterContainerView.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func setupTableView() {
        // Keep the scrollable height stable when starting or stopping the spinner.
        tableView.tableFooterView = loadingFooter

        let emptyContainer = UIView()
        emptyContainer.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: emptyContainer.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: emptyContainer.leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: emptyContainer.trailingAnchor, constant: -24),
        ])
        tableView.backgroundView = emptyContainer

        view.addSubview(tableView)
    }

    private func makeLevelChip(title: String, tag: Int) -> UIButton {
        let button = UIButton(configuration: .filled())
        button.tag = tag
        button.accessibilityLabel = tag < 0 ? "全部级别" : (LogLevel(rawValue: tag)?.displayName ?? title)
        button.addTarget(self, action: #selector(handleLevelChipTapped(_:)), for: .touchUpInside)
        return button
    }

    private func updateLevelChipStyles() {
        for button in levelButtons {
            let level = button.tag >= 0 ? LogLevel(rawValue: button.tag) : nil
            let isSelected = (level == selectedLevel)
            let title = level?.shortCode ?? "全部"
            let accent = level?.badgeColor ?? .systemBlue

            var config = UIButton.Configuration.filled()
            config.cornerStyle = .capsule
            config.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 11, bottom: 5, trailing: 11)
            config.baseBackgroundColor = isSelected ? accent : .tertiarySystemFill
            config.baseForegroundColor = isSelected ? .white : (level?.badgeColor ?? .label)

            var attrs = AttributeContainer()
            attrs.font = UIFont.systemFont(ofSize: 12.5, weight: isSelected ? .semibold : .medium)
            config.attributedTitle = AttributedString(title, attributes: attrs)

            button.configuration = config
            button.accessibilityTraits = isSelected ? [.button, .selected] : [.button]
        }
    }

    private func rebuildModuleFilterMenu() {
        let currentSelection = selectedModule
        var actions: [UIAction] = [
            UIAction(
                title: "全部模块",
                state: currentSelection == nil ? .on : .off
            ) { [weak self] _ in
                self?.selectedModule = nil
                self?.rebuildModuleFilterMenu()
                self?.reloadPages()
            },
        ]

        for moduleName in availableModules {
            actions.append(
                UIAction(
                    title: moduleName,
                    state: currentSelection == moduleName ? .on : .off
                ) { [weak self] _ in
                    self?.selectedModule = moduleName
                    self?.rebuildModuleFilterMenu()
                    self?.reloadPages()
                }
            )
        }

        moduleFilterButton.menu = UIMenu(title: "按模块筛选", children: actions)

        if var config = moduleFilterButton.configuration {
            var attrs = AttributeContainer()
            attrs.font = UIFont.systemFont(ofSize: 12.5, weight: .medium)
            config.attributedTitle = AttributedString(currentSelection ?? "全部模块", attributes: attrs)
            moduleFilterButton.configuration = config
        }
    }

    // MARK: - Loading & Filtering

    private func reloadLogs() {
        snapshot = nil
        reloadPages()
    }

    private var currentQuery: LogEntryQuery {
        LogEntryQuery(
            level: selectedLevel,
            module: selectedModule,
            keyword: searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private func reloadPages() {
        loadTask?.cancel()
        exportTask?.cancel()
        isExporting = false
        loadGeneration = UUID()
        pendingPage = nil
        isLoading = false
        nextOffset = 0
        filteredEntries = []
        tableView.reloadData()
        tableView.setContentOffset(CGPoint(x: 0, y: -tableView.adjustedContentInset.top), animated: false)
        loadNextPage()
    }

    private func loadNextPage() {
        guard !isLoading, let offset = nextOffset else { return }
        isLoading = true
        loadingIndicator.startAnimating()
        updateSummaryText()
        updateEmptyState()
        updateBarButtonStates()

        let logStore = store
        let existingSnapshot = snapshot
        let query = currentQuery
        let generation = loadGeneration
        let pageSize = Self.pageSize
        loadTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let loadedSnapshot = try? existingSnapshot ?? logStore.makeReadSnapshot() else { return }
            // A refresh may remove the selected module; query the remaining logs in that case.
            let effectiveQuery = LogEntryQuery(
                level: query.level,
                module: query.module.flatMap { loadedSnapshot.availableModules.contains($0) ? $0 : nil },
                keyword: query.keyword
            )
            guard let page = try? loadedSnapshot.loadPage(
                after: offset, limit: pageSize, query: effectiveQuery
            ) else { return }
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.loadGeneration == generation else { return }
                self.loadTask = nil
                self.pendingPage = PendingPage(
                    snapshot: loadedSnapshot, page: page, selectedModule: effectiveQuery.module
                )
                self.applyPendingPageIfIdle()
            }
        }
    }

    private func applyPendingPageIfIdle() {
        // UITableView updates can cancel deceleration or clamp a bouncing offset.
        // Keep the completed page buffered until the user's scroll finishes naturally.
        guard !tableView.isTracking, !tableView.isDragging, !tableView.isDecelerating else { return }
        if retentionRefreshPending {
            retentionRefreshPending = false
            let cutoff = retentionCutoff
            let oldCount = filteredEntries.count
            filteredEntries.removeAll { $0.timestamp < cutoff }
            if filteredEntries.count != oldCount {
                // Entries are newest-first, so expiration removes only the oldest tail.
                // Keep the current offset and the immutable snapshot's page offsets.
                tableView.reloadData()
            }
            updateSummaryText()
            updateEmptyState()
            updateBarButtonStates()
        }
        guard let pendingPage else { return }
        self.pendingPage = nil
        snapshot = pendingPage.snapshot
        totalDiskBytes = pendingPage.snapshot.totalDiskBytes
        availableModules = pendingPage.snapshot.availableModules
        selectedModule = pendingPage.selectedModule
        nextOffset = pendingPage.page.nextOffset
        loadingIndicator.stopAnimating()
        rebuildModuleFilterMenu()

        let firstNewRow = filteredEntries.count
        let cutoff = retentionCutoff
        let entries = pendingPage.page.entries.filter { $0.timestamp >= cutoff }
        filteredEntries.append(contentsOf: entries)
        if firstNewRow == 0 {
            tableView.reloadData()
        } else if !entries.isEmpty {
            let paths = (firstNewRow..<filteredEntries.count).map { IndexPath(row: $0, section: 0) }
            UIView.performWithoutAnimation {
                tableView.insertRows(at: paths, with: .none)
            }
        }
        tableView.layoutIfNeeded()
        isLoading = false
        updateSummaryText()
        updateEmptyState()
        updateBarButtonStates()
        loadMoreIfAtBottom()
    }

    private func loadMoreIfAtBottom() {
        guard !filteredEntries.isEmpty else { return }
        let visibleBottom = tableView.contentOffset.y + tableView.bounds.height - tableView.adjustedContentInset.bottom
        if visibleBottom >= tableView.contentSize.height {
            loadNextPage()
        }
    }

    private func updateSummaryText() {
        let sizeText = ByteCountFormatter.string(fromByteCount: totalDiskBytes, countStyle: .file)
        guard let snapshot else {
            summaryLabel.text = "正在加载日志…"
            return
        }
        let totalCount = snapshot.retainedCount(since: retentionCutoff)
        let hasFilters = selectedLevel != nil || selectedModule != nil || !currentQuery.keyword.isEmpty
        if hasFilters {
            let prefix = nextOffset == nil ? "筛选结果" : "已加载筛选结果"
            summaryLabel.text = "\(prefix) \(filteredEntries.count) / \(totalCount) 条 · 占用 \(sizeText)"
        } else {
            summaryLabel.text = "已加载 \(filteredEntries.count) / \(totalCount) 条日志 · 占用 \(sizeText)"
        }
    }

    private func updateEmptyState() {
        if isLoading, filteredEntries.isEmpty {
            emptyLabel.text = "正在加载日志…"
            tableView.backgroundView?.isHidden = false
        } else if snapshot?.retainedCount(since: retentionCutoff) == 0 {
            emptyLabel.text = "暂无运行日志"
            tableView.backgroundView?.isHidden = false
        } else if filteredEntries.isEmpty {
            emptyLabel.text = "没有符合筛选条件的日志"
            tableView.backgroundView?.isHidden = false
        } else {
            tableView.backgroundView?.isHidden = true
        }
    }

    private func updateBarButtonStates() {
        clearBarButtonItem.isEnabled = (snapshot?.retainedCount(since: retentionCutoff) ?? 0) > 0
        exportBarButtonItem.isEnabled = !filteredEntries.isEmpty && !isExporting
    }

    private var retentionCutoff: Date {
        Date().addingTimeInterval(-Double(store.retentionPolicy.maxAgeHours) * 3600)
    }

    // MARK: - Actions

    @objc private func handleLevelChipTapped(_ sender: UIButton) {
        selectedLevel = sender.tag >= 0 ? LogLevel(rawValue: sender.tag) : nil
        updateLevelChipStyles()
        reloadPages()
    }

    @objc private func handleExportTapped() {
        guard let snapshot, !filteredEntries.isEmpty, !isExporting else { return }
        isExporting = true
        updateBarButtonStates()
        let logStore = store
        let query = currentQuery
        let generation = loadGeneration
        exportTask = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let entries = try snapshot.matchingEntries(query: query)
                try Task.checkCancellation()
                let exportURL = try logStore.exportPlainTextFile(entries: entries)
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.loadGeneration == generation else { return }
                    self.isExporting = false
                    self.exportTask = nil
                    self.updateBarButtonStates()
                    let activityController = UIActivityViewController(
                        activityItems: [exportURL], applicationActivities: nil
                    )
                    if let popover = activityController.popoverPresentationController {
                        popover.barButtonItem = self.exportBarButtonItem
                    }
                    self.present(activityController, animated: true)
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.loadGeneration == generation else { return }
                    self.isExporting = false
                    self.exportTask = nil
                    self.updateBarButtonStates()
                    self.presentErrorAlert(title: "导出日志失败", message: error.localizedDescription)
                }
            }
        }
    }

    @objc private func handleClearTapped() {
        let sheet = UIAlertController(
            title: "清空所有日志",
            message: "确定要删除本地保存的全部运行日志吗？此操作不可撤销。",
            preferredStyle: .actionSheet
        )
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        sheet.addAction(UIAlertAction(title: "清空日志", style: .destructive) { [weak self] _ in
            self?.performClearAll()
        })
        if let popover = sheet.popoverPresentationController {
            popover.barButtonItem = clearBarButtonItem
        }
        present(sheet, animated: true)
    }

    private func performClearAll() {
        do {
            try store.clearAll()
            selectedModule = nil
            reloadLogs()
        } catch {
            presentErrorAlert(title: "清空日志失败", message: error.localizedDescription)
        }
    }

    private func presentErrorAlert(title: String, message: String) {
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }
}

// MARK: - UISearchResultsUpdating

extension LogViewerViewController: UISearchResultsUpdating {
    public func updateSearchResults(for searchController: UISearchController) {
        let query = searchController.searchBar.text ?? ""
        guard query != searchKeyword else { return }
        searchKeyword = query
        reloadPages()
    }
}

// MARK: - UITableViewDataSource & UITableViewDelegate

extension LogViewerViewController: UITableViewDataSource, UITableViewDelegate {
    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        loadMoreIfAtBottom()
    }

    public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            applyPendingPageIfIdle()
        }
    }

    public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        applyPendingPageIfIdle()
    }

    public func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        applyPendingPageIfIdle()
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        filteredEntries.count
    }

    public func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: LogEntryCell.reuseIdentifier,
            for: indexPath
        ) as? LogEntryCell else {
            return UITableViewCell()
        }
        cell.configure(with: filteredEntries[indexPath.row])
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard filteredEntries.indices.contains(indexPath.row) else { return }
        let detailVC = LogEntryDetailViewController(entry: filteredEntries[indexPath.row])
        navigationController?.pushViewController(detailVC, animated: true)
    }
}
#endif
