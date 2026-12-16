// BgmLogger
// Log viewer controller opened from Settings: level/module filters, keyword search,
// single-entry inspection, log file export, and log clearing.

#if canImport(UIKit)
import UIKit

/// Interactive viewer for locally persisted application logs.
public final class LogViewerViewController: UIViewController {
    private let store: LogFileStore

    private var allEntries: [LogEntry] = []
    private var filteredEntries: [LogEntry] = []
    private var availableModules: [String] = []
    private var totalDiskBytes: Int64 = 0

    private var selectedLevel: LogLevel? // `nil` means all levels
    private var selectedModule: String?  // `nil` means all modules
    private var searchKeyword: String = ""
    private var loadTask: Task<Void, Never>?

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
        view.keyboardDismissMode = .onDrag
        view.dataSource = self
        view.delegate = self
        view.register(LogEntryCell.self, forCellReuseIdentifier: LogEntryCell.reuseIdentifier)
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let refreshControl = UIRefreshControl()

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
        reloadLogs()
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
        refreshControl.addTarget(self, action: #selector(handlePullToRefresh), for: .valueChanged)
        tableView.refreshControl = refreshControl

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
                self?.applyFilters()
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
                    self?.applyFilters()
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
        loadTask?.cancel()
        let logStore = store
        loadTask = Task { [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) {
                (logStore.loadEntries(), logStore.totalDiskBytes())
            }.value
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.allEntries = loaded.0
                self.totalDiskBytes = loaded.1
                self.availableModules = Array(Set(loaded.0.map(\.module))).sorted()
                if let selectedModule = self.selectedModule,
                   !self.availableModules.contains(selectedModule) {
                    self.selectedModule = nil
                }
                self.rebuildModuleFilterMenu()
                self.applyFilters()
                self.refreshControl.endRefreshing()
            }
        }
    }

    private func applyFilters() {
        let trimmedKeyword = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)

        filteredEntries = allEntries.filter { entry in
            if let selectedLevel, entry.level != selectedLevel {
                return false
            }
            if let selectedModule, entry.module != selectedModule {
                return false
            }
            if !trimmedKeyword.isEmpty {
                let matchesMessage = entry.message.localizedCaseInsensitiveContains(trimmedKeyword)
                let matchesModule = entry.module.localizedCaseInsensitiveContains(trimmedKeyword)
                let matchesFile = entry.file.localizedCaseInsensitiveContains(trimmedKeyword)
                let matchesFunction = entry.function.localizedCaseInsensitiveContains(trimmedKeyword)
                if !(matchesMessage || matchesModule || matchesFile || matchesFunction) {
                    return false
                }
            }
            return true
        }

        updateSummaryText()
        updateEmptyState()
        updateBarButtonStates()
        tableView.reloadData()
    }

    private func updateSummaryText() {
        let sizeText = ByteCountFormatter.string(fromByteCount: totalDiskBytes, countStyle: .file)
        if filteredEntries.count == allEntries.count {
            summaryLabel.text = "共 \(allEntries.count) 条日志 · 占用 \(sizeText)"
        } else {
            summaryLabel.text = "筛选结果 \(filteredEntries.count) / \(allEntries.count) 条 · 占用 \(sizeText)"
        }
    }

    private func updateEmptyState() {
        if allEntries.isEmpty {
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
        clearBarButtonItem.isEnabled = !allEntries.isEmpty
        exportBarButtonItem.isEnabled = !filteredEntries.isEmpty
    }

    // MARK: - Actions

    @objc private func handlePullToRefresh() {
        reloadLogs()
    }

    @objc private func handleLevelChipTapped(_ sender: UIButton) {
        selectedLevel = sender.tag >= 0 ? LogLevel(rawValue: sender.tag) : nil
        updateLevelChipStyles()
        applyFilters()
    }

    @objc private func handleExportTapped() {
        guard !filteredEntries.isEmpty else { return }
        do {
            let exportURL = try store.exportPlainTextFile(entries: filteredEntries)
            let activityController = UIActivityViewController(
                activityItems: [exportURL],
                applicationActivities: nil
            )
            if let popover = activityController.popoverPresentationController {
                popover.barButtonItem = exportBarButtonItem
            }
            present(activityController, animated: true)
        } catch {
            presentErrorAlert(title: "导出日志失败", message: error.localizedDescription)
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
        applyFilters()
    }
}

// MARK: - UITableViewDataSource & UITableViewDelegate

extension LogViewerViewController: UITableViewDataSource, UITableViewDelegate {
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
