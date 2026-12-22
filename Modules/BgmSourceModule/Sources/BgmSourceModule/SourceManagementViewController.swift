#if canImport(UIKit)
import BgmSourceParser
import UIKit
import UniformTypeIdentifiers

/// Entry view controller for the "源" tab, managing installed search source `.zip` modules:
/// local `.zip` import, remote URL `.zip` download & import, priority reordering, enable/disable toggles,
/// update checks, and navigation into `SourceDetailViewController`.
public final class SourceManagementViewController: UIViewController {
    private let store: SourceModuleStore
    private let updateClient: SourceUpdateClient
    private let iconLoader: SourceIconLoader
    private let onInstallRecommendedSources: (() -> Void)?

    private var sources: [InstalledSourceRecord] = []
    private var hasLoadedOnce = false
    private var isPerformingImportOrUpdate = false

    private lazy var tableView: UITableView = {
        let view = UITableView(frame: .zero, style: .plain)
        view.backgroundColor = .systemBackground
        view.alwaysBounceVertical = true
        view.rowHeight = UITableView.automaticDimension
        view.estimatedRowHeight = 92
        view.separatorInset = UIEdgeInsets(top: 0, left: 72, bottom: 0, right: 0)
        view.dataSource = self
        view.delegate = self
        view.register(
            SourceModuleCell.self,
            forCellReuseIdentifier: SourceModuleCell.reuseIdentifier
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
        let config = UIImage.SymbolConfiguration(pointSize: 34, weight: .regular)
        let imageView = UIImageView(image: UIImage(systemName: "globe", withConfiguration: config))
        imageView.tintColor = .tertiaryLabel
        imageView.contentMode = .scaleAspectFit
        return imageView
    }()

    private let emptyTitleLabel: UILabel = {
        let label = UILabel()
        label.text = "暂未安装搜索源"
        label.font = .systemFont(ofSize: 16, weight: .medium)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    private let emptySubtitleLabel: UILabel = {
        let label = UILabel()
        label.text = "点击右上角“+”从本地 .zip 文件或网络链接导入搜索源模块"
        label.font = .systemFont(ofSize: 13.5, weight: .regular)
        label.textColor = .tertiaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    private lazy var emptyAddButton: UIButton = {
        var config = UIButton.Configuration.filled()
        config.title = "添加搜索源"
        config.image = UIImage(systemName: "plus")
        config.imagePadding = 6
        config.contentInsets = NSDirectionalEdgeInsets(top: 9, leading: 20, bottom: 9, trailing: 20)
        let button = UIButton(configuration: config)
        button.addTarget(self, action: #selector(handleAddButtonTapped), for: .touchUpInside)
        return button
    }()

    private lazy var emptyStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [emptyIconView, emptyTitleLabel, emptySubtitleLabel, emptyAddButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.setCustomSpacing(16, after: emptySubtitleLabel)
        stack.isHidden = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    public init(
        store: SourceModuleStore = SourceModuleStore(),
        updateClient: SourceUpdateClient = SourceUpdateClient(),
        onInstallRecommendedSources: (() -> Void)? = nil
    ) {
        self.store = store
        self.updateClient = updateClient
        self.iconLoader = .shared
        self.onInstallRecommendedSources = onInstallRecommendedSources
        super.init(nibName: nil, bundle: nil)
        self.title = "搜索源"
        self.navigationItem.backButtonDisplayMode = .minimal
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        setupNavigationItems()
        setupViews()
        loadSources(showSpinner: true)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if hasLoadedOnce {
            loadSources(showSpinner: false)
        }
    }

    /// Reloads the installed source list from `SourceModuleStore`.
    public func reloadSources() {
        guard isViewLoaded else { return }
        loadSources(showSpinner: false)
    }

    /// Imports or upgrades a search source from a local `.zip` file URL (e.g. from Share/Open-In or file picker).
    public func importSource(fromLocalFileURL fileURL: URL) {
        guard !isPerformingImportOrUpdate else { return }
        setBusy(true)
        let moduleStore = store
        let loader = iconLoader

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.setBusy(false) }

            do {
                let outcome = try await moduleStore.installOrUpdate(fromLocalFileURL: fileURL)
                loader.invalidate(packageName: outcome.record.packageName)
                self.loadSources(showSpinner: false)
                self.presentInstallOutcomeNotice(outcome)
            } catch {
                BgmSourceModule.logger.e("Local source import failed (\(fileURL.lastPathComponent))", error: error)
                self.presentAlert(title: "导入搜索源失败", message: error.localizedDescription)
            }
        }
    }

    // MARK: - Setup

    private func setupNavigationItems() {
        var actions: [UIAction] = [
            UIAction(
                title: "从本地文件导入 (.zip)",
                image: UIImage(systemName: "folder")
            ) { [weak self] _ in
                self?.presentDocumentPicker()
            },
            UIAction(
                title: "从网络链接导入 (URL)",
                image: UIImage(systemName: "link")
            ) { [weak self] _ in
                self?.presentRemoteURLPrompt()
            },
        ]
        if onInstallRecommendedSources != nil {
            actions.append(
                UIAction(
                    title: "安装推荐模块",
                    image: UIImage(systemName: "square.and.arrow.down")
                ) { [weak self] _ in
                    self?.onInstallRecommendedSources?()
                }
            )
        }
        let addMenu = UIMenu(
            title: "添加搜索源",
            children: actions
        )

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .add,
            primaryAction: nil,
            menu: addMenu
        )
        navigationItem.rightBarButtonItem?.accessibilityLabel = "添加搜索源"
        updateSortBarButton()
    }

    private func updateSortBarButton() {
        guard sources.count >= 2 else {
            if tableView.isEditing {
                tableView.setEditing(false, animated: true)
            }
            navigationItem.leftBarButtonItem = nil
            return
        }

        let title = tableView.isEditing ? "完成" : "排序"
        let style: UIBarButtonItem.Style = tableView.isEditing ? .done : .plain
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: title,
            style: style,
            target: self,
            action: #selector(handleToggleSortEditing)
        )
        navigationItem.leftBarButtonItem?.isEnabled = !isPerformingImportOrUpdate
    }

    private func setupViews() {
        refreshControl.addTarget(self, action: #selector(handlePullToRefresh), for: .valueChanged)
        tableView.refreshControl = refreshControl

        view.addSubview(tableView)
        view.addSubview(emptyStackView)
        view.addSubview(activityIndicator)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyStackView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyStackView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyStackView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            emptyStackView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),

            activityIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    // MARK: - Loading & State

    private func loadSources(showSpinner: Bool) {
        if showSpinner && sources.isEmpty {
            activityIndicator.startAnimating()
        }

        let moduleStore = store
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if !self.isPerformingImportOrUpdate {
                    self.activityIndicator.stopAnimating()
                }
                self.refreshControl.endRefreshing()
            }

            do {
                let list = try await moduleStore.listSources()
                self.sources = list
                self.hasLoadedOnce = true
                self.tableView.reloadData()
                self.emptyStackView.isHidden = !list.isEmpty
                self.tableView.isHidden = list.isEmpty
                self.updateSortBarButton()
            } catch {
                BgmSourceModule.logger.e("Failed to load installed sources", error: error)
                self.presentAlert(title: "加载搜索源失败", message: error.localizedDescription)
            }
        }
    }

    private func setBusy(_ busy: Bool) {
        isPerformingImportOrUpdate = busy
        navigationItem.rightBarButtonItem?.isEnabled = !busy
        navigationItem.leftBarButtonItem?.isEnabled = !busy
        emptyAddButton.isEnabled = !busy
        if busy {
            activityIndicator.startAnimating()
        } else {
            activityIndicator.stopAnimating()
        }
    }

    // MARK: - User Actions (Import / Reorder / Update / Uninstall)

    @objc private func handlePullToRefresh() {
        loadSources(showSpinner: false)
    }

    @objc private func handleToggleSortEditing() {
        tableView.setEditing(!tableView.isEditing, animated: true)
        updateSortBarButton()
    }

    @objc private func handleAddButtonTapped() {
        let sheet = UIAlertController(title: "添加搜索源", message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "从本地文件导入 (.zip)", style: .default) { [weak self] _ in
            self?.presentDocumentPicker()
        })
        sheet.addAction(UIAlertAction(title: "从网络链接导入 (URL)", style: .default) { [weak self] _ in
            self?.presentRemoteURLPrompt()
        })
        if onInstallRecommendedSources != nil {
            sheet.addAction(UIAlertAction(title: "安装推荐模块", style: .default) { [weak self] _ in
                self?.onInstallRecommendedSources?()
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = emptyAddButton
            popover.sourceRect = emptyAddButton.bounds
        }
        present(sheet, animated: true)
    }

    private func presentDocumentPicker() {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.zip, .archive],
            asCopy: true
        )
        picker.allowsMultipleSelection = false
        picker.delegate = self
        present(picker, animated: true)
    }

    private func presentRemoteURLPrompt() {
        let alert = UIAlertController(
            title: "从网络链接导入",
            message: "请输入搜索源 .zip 压缩包的完整 http(s) 下载链接：",
            preferredStyle: .alert
        )
        alert.addTextField { textField in
            textField.placeholder = "https://example.com/source.zip"
            textField.keyboardType = .URL
            textField.autocapitalizationType = .none
            textField.autocorrectionType = .no
            textField.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "下载并导入", style: .default) { [weak self, weak alert] _ in
            guard let self,
                  let rawURL = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawURL.isEmpty else {
                return
            }
            self.importFromRemoteURLString(rawURL)
        })
        present(alert, animated: true)
    }

    private func importFromRemoteURLString(_ rawURL: String) {
        guard !isPerformingImportOrUpdate else { return }
        setBusy(true)
        let client = updateClient
        let moduleStore = store
        let loader = iconLoader

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.setBusy(false) }

            do {
                let zipData = try await client.downloadZip(fromURLString: rawURL)
                let outcome = try await moduleStore.installOrUpdate(zipData: zipData)
                loader.invalidate(packageName: outcome.record.packageName)
                self.loadSources(showSpinner: false)
                self.presentInstallOutcomeNotice(outcome)
            } catch {
                BgmSourceModule.logger.e("Remote source import failed (\(rawURL))", error: error)
                self.presentAlert(title: "网络导入失败", message: error.localizedDescription)
            }
        }
    }

    private func checkUpdate(for record: InstalledSourceRecord) {
        guard !isPerformingImportOrUpdate else { return }
        setBusy(true)
        let client = updateClient

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.setBusy(false) }

            do {
                let result = try await client.checkForUpdate(for: record)
                switch result {
                case .upToDate(_, let remoteVersionName, _):
                    self.presentAlert(
                        title: "已是最新版本",
                        message: "“\(record.name)”当前版本 v\(record.versionName)（远程 v\(remoteVersionName)）无需更新。"
                    )

                case .incompatibleParserVersion(_, let remoteManifest, let currentParserVersion):
                    self.presentAlert(
                        title: "解析器版本不兼容",
                        message: "新版本 v\(remoteManifest.versionName) 要求解析器范围 \(remoteManifest.compatibleParserVersion ?? "")，当前引擎版本为 v\(currentParserVersion)。"
                    )

                case .updateAvailable(_, let remoteManifest):
                    self.promptApplyUpdate(for: record, remoteManifest: remoteManifest)
                }
            } catch {
                BgmSourceModule.logger.e("Update check failed for '\(record.packageName)'", error: error)
                self.presentAlert(title: "检查更新失败", message: error.localizedDescription)
            }
        }
    }

    private func promptApplyUpdate(
        for record: InstalledSourceRecord,
        remoteManifest: SourceRemoteUpdateManifest
    ) {
        var message = "“\(record.name)”发现新版本 v\(remoteManifest.versionName)。"
        if let changelog = remoteManifest.changelog, !changelog.isEmpty {
            message += "\n\n更新说明：\n\(changelog)"
        }
        let alert = UIAlertController(title: "发现可用更新", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "稍后", style: .cancel))
        alert.addAction(UIAlertAction(title: "立即更新", style: .default) { [weak self] _ in
            self?.applyUpdate(for: record.packageName, remoteManifest: remoteManifest)
        })
        present(alert, animated: true)
    }

    private func applyUpdate(for packageName: String, remoteManifest: SourceRemoteUpdateManifest) {
        setBusy(true)
        let client = updateClient
        let moduleStore = store
        let loader = iconLoader

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.setBusy(false) }

            do {
                let outcome = try await client.performUpdate(
                    for: packageName,
                    using: remoteManifest,
                    in: moduleStore
                )
                loader.invalidate(packageName: packageName)
                self.loadSources(showSpinner: false)
                self.presentInstallOutcomeNotice(outcome)
            } catch {
                BgmSourceModule.logger.e("Update failed for '\(packageName)'", error: error)
                self.presentAlert(title: "更新失败", message: error.localizedDescription)
            }
        }
    }

    private func confirmUninstall(record: InstalledSourceRecord, sourceRect: CGRect?) {
        let alert = UIAlertController(
            title: "卸载“\(record.name)”",
            message: "卸载后将删除该搜索源压缩包及其保存的所有持久化数据与 Cookie。",
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "卸载", style: .destructive) { [weak self] _ in
            self?.performUninstall(packageName: record.packageName)
        })
        if let popover = alert.popoverPresentationController {
            popover.sourceView = tableView
            popover.sourceRect = sourceRect ?? CGRect(x: tableView.bounds.midX, y: tableView.bounds.midY, width: 1, height: 1)
        }
        present(alert, animated: true)
    }

    private func performUninstall(packageName: String) {
        let moduleStore = store
        let loader = iconLoader
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await moduleStore.uninstall(packageName: packageName)
                loader.invalidate(packageName: packageName)
                self.loadSources(showSpinner: false)
            } catch {
                BgmSourceModule.logger.e("Uninstall failed for '\(packageName)'", error: error)
                self.presentAlert(title: "卸载失败", message: error.localizedDescription)
            }
        }
    }

    private func presentInstallOutcomeNotice(_ outcome: SourceInstallOutcome) {
        switch outcome {
        case .installed(let record):
            presentAlert(
                title: "导入成功",
                message: "已安装搜索源“\(record.name)”（v\(record.versionName)）。"
            )
        case .updated(let previousVersionName, _, let record):
            presentAlert(
                title: "更新成功",
                message: "搜索源“\(record.name)”已从 v\(previousVersionName) 更新至 v\(record.versionName)。"
            )
        }
    }

    private func presentAlert(title: String, message: String) {
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }
}

// MARK: - UITableViewDataSource & UITableViewDelegate

extension SourceManagementViewController: UITableViewDataSource, UITableViewDelegate {
    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sources.count
    }

    public func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: SourceModuleCell.reuseIdentifier,
            for: indexPath
        ) as? SourceModuleCell else {
            return UITableViewCell()
        }

        let record = sources[indexPath.row]
        cell.configure(with: record, store: store, iconLoader: iconLoader)
        cell.onToggleEnabled = { [weak self] isOn in
            self?.handleToggleEnabled(isOn, packageName: record.packageName)
        }
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard sources.indices.contains(indexPath.row) else { return }

        let record = sources[indexPath.row]
        let detailVC = SourceDetailViewController(
            record: record,
            store: store,
            updateClient: updateClient,
            onDidUpdateRecord: { [weak self] updated in
                guard let self else { return }
                if let idx = self.sources.firstIndex(where: { $0.packageName == updated.packageName }) {
                    self.sources[idx] = updated
                    self.tableView.reloadRows(at: [IndexPath(row: idx, section: 0)], with: .none)
                } else {
                    self.loadSources(showSpinner: false)
                }
            },
            onDidUninstall: { [weak self] _ in
                self?.loadSources(showSpinner: false)
            }
        )
        navigationController?.pushViewController(detailVC, animated: true)
    }

    public func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        sources.count >= 2
    }

    public func tableView(
        _ tableView: UITableView,
        moveRowAt sourceIndexPath: IndexPath,
        to destinationIndexPath: IndexPath
    ) {
        guard sourceIndexPath.row != destinationIndexPath.row,
              sources.indices.contains(sourceIndexPath.row),
              sources.indices.contains(destinationIndexPath.row) else {
            return
        }

        let moved = sources.remove(at: sourceIndexPath.row)
        sources.insert(moved, at: destinationIndexPath.row)

        let from = sourceIndexPath.row
        let to = destinationIndexPath.row
        let moduleStore = store

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                self.sources = try await moduleStore.moveSource(from: from, to: to)
            } catch {
                self.loadSources(showSpinner: false)
                self.presentAlert(title: "保存排序失败", message: error.localizedDescription)
            }
        }
    }

    public func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard sources.indices.contains(indexPath.row) else { return nil }
        let record = sources[indexPath.row]

        var actions: [UIContextualAction] = []

        let deleteAction = UIContextualAction(style: .destructive, title: "卸载") { [weak self] _, _, completion in
            let cellRect = tableView.rectForRow(at: indexPath)
            self?.confirmUninstall(record: record, sourceRect: cellRect)
            completion(true)
        }
        actions.append(deleteAction)

        if record.updateURL != nil {
            let updateAction = UIContextualAction(style: .normal, title: "更新") { [weak self] _, _, completion in
                self?.checkUpdate(for: record)
                completion(true)
            }
            updateAction.backgroundColor = .systemBlue
            actions.append(updateAction)
        }

        let config = UISwipeActionsConfiguration(actions: actions)
        config.performsFirstActionWithFullSwipe = false
        return config
    }

    private func handleToggleEnabled(_ isEnabled: Bool, packageName: String) {
        let moduleStore = store
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let updated = try await moduleStore.setEnabled(isEnabled, forPackageName: packageName)
                if let idx = self.sources.firstIndex(where: { $0.packageName == packageName }) {
                    self.sources[idx] = updated
                    self.tableView.reloadRows(at: [IndexPath(row: idx, section: 0)], with: .none)
                }
            } catch {
                self.loadSources(showSpinner: false)
                self.presentAlert(title: "更新启用状态失败", message: error.localizedDescription)
            }
        }
    }
}

// MARK: - UIDocumentPickerDelegate

extension SourceManagementViewController: UIDocumentPickerDelegate {
    public func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        guard let firstURL = urls.first else { return }
        importSource(fromLocalFileURL: firstURL)
    }
}
#endif
