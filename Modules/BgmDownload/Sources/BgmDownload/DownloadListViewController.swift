// BgmDownload
// Main download management view controller with status filtering, progress updates, and file actions.

#if canImport(UIKit)
import Photos
import UIKit

/// Entry screen displaying downloading, queued, completed, and failed video tasks.
public final class DownloadListViewController: UIViewController {
    private struct Section {
        let category: DownloadStatusCategory
        let tasks: [DownloadTaskRecord]
    }

    private let manager: DownloadManager
    private let onPlayVideo: ((DownloadTaskRecord, URL) -> Void)?

    private var selectedFilter: DownloadFilter = .all
    private var sections: [Section] = []
    private var tasksObserver: NSObjectProtocol?
    private var progressObserver: NSObjectProtocol?
    private var pendingExportCleanupURL: URL?
    private var isSavingToPhotos = false

    private let filterBarView: DownloadStatusFilterBarView = {
        let view = DownloadStatusFilterBarView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private lazy var tableView: UITableView = {
        let view = UITableView(frame: .zero, style: .insetGrouped)
        view.backgroundColor = .systemGroupedBackground
        view.rowHeight = UITableView.automaticDimension
        view.estimatedRowHeight = 88
        view.dataSource = self
        view.delegate = self
        view.register(DownloadTaskCell.self, forCellReuseIdentifier: DownloadTaskCell.reuseIdentifier)
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let emptyIconView: UIImageView = {
        let config = UIImage.SymbolConfiguration(pointSize: 34, weight: .regular)
        let view = UIImageView(image: UIImage(systemName: "arrow.down.circle", withConfiguration: config))
        view.tintColor = .tertiaryLabel
        view.contentMode = .scaleAspectFit
        return view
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

    public init(
        manager: DownloadManager,
        onPlayVideo: ((DownloadTaskRecord, URL) -> Void)? = nil
    ) {
        self.manager = manager
        self.onPlayVideo = onPlayVideo
        super.init(nibName: nil, bundle: nil)
        title = "缓存下载"
        hidesBottomBarWhenPushed = true
        navigationItem.backButtonDisplayMode = .minimal
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let tasksObserver {
            NotificationCenter.default.removeObserver(tasksObserver)
        }
        if let progressObserver {
            NotificationCenter.default.removeObserver(progressObserver)
        }
        if let pendingExportCleanupURL {
            try? FileManager.default.removeItem(at: pendingExportCleanupURL)
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .never
        configureNavigationBarAppearance()
        setupViews()
        observeManager()
        rebuildSections()
    }

    private func configureNavigationBarAppearance() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = filterBarView.backgroundColor
        appearance.shadowColor = .clear

        navigationItem.standardAppearance = appearance
        navigationItem.scrollEdgeAppearance = appearance
        navigationItem.compactAppearance = appearance
        navigationItem.compactScrollEdgeAppearance = appearance
    }

    private func setupViews() {
        filterBarView.onSelectFilter = { [weak self] filter in
            self?.selectedFilter = filter
            self?.rebuildSections()
        }

        view.addSubview(filterBarView)
        view.addSubview(tableView)
        view.addSubview(emptyStackView)

        NSLayoutConstraint.activate([
            filterBarView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            filterBarView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            filterBarView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            tableView.topAnchor.constraint(equalTo: filterBarView.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyStackView.centerXAnchor.constraint(equalTo: tableView.centerXAnchor),
            emptyStackView.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
            emptyStackView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            emptyStackView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),
        ])
    }

    private func observeManager() {
        tasksObserver = NotificationCenter.default.addObserver(
            forName: DownloadManager.didUpdateTasksNotification,
            object: manager,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.rebuildSections()
            }
        }

        progressObserver = NotificationCenter.default.addObserver(
            forName: DownloadManager.didUpdateTaskProgressNotification,
            object: manager,
            queue: .main
        ) { [weak self] notification in
            guard let event = notification.userInfo?[DownloadManager.progressEventUserInfoKey]
                as? DownloadManager.TaskProgressEvent else {
                return
            }
            Task { @MainActor [weak self] in
                self?.applyProgressEvent(event)
            }
        }
    }

    private func rebuildSections() {
        let allTasks = manager.tasks

        var counts: [DownloadFilter: Int] = [.all: allTasks.count]
        for task in allTasks {
            counts[.category(task.state.category), default: 0] += 1
        }
        filterBarView.updateCounts(counts)

        let filtered = allTasks.filter { selectedFilter.matches($0) }
        var built: [Section] = []
        for category in DownloadStatusCategory.allCases {
            var group = filtered.filter { $0.state.category == category }
            if category == .finished {
                group.sort { lhs, rhs in
                    Self.sortTimestamp(for: lhs) > Self.sortTimestamp(for: rhs)
                }
            }
            if !group.isEmpty {
                built.append(Section(category: category, tasks: group))
            }
        }
        sections = built
        tableView.reloadData()
        updateEmptyState(totalCount: allTasks.count)
    }

    private func applyProgressEvent(_ event: DownloadManager.TaskProgressEvent) {
        guard let visibleCells = tableView.visibleCells as? [DownloadTaskCell] else { return }
        for cell in visibleCells where cell.taskID == event.id {
            cell.updateProgress(state: event.state)
        }
    }

    private func updateEmptyState(totalCount: Int) {
        guard sections.isEmpty else {
            emptyStackView.isHidden = true
            return
        }
        if totalCount == 0 {
            emptyTitleLabel.text = "暂无下载任务"
            emptySubtitleLabel.text = "在番剧播放页点击右上角下载图标即可缓存剧集"
            emptySubtitleLabel.isHidden = false
        } else {
            emptyTitleLabel.text = "暂无「\(selectedFilter.displayName)」任务"
            emptySubtitleLabel.text = nil
            emptySubtitleLabel.isHidden = true
        }
        emptyStackView.isHidden = false
    }

    private static func sortTimestamp(for task: DownloadTaskRecord) -> Date {
        switch task.state {
        case .completed(_, _, let completedAt):
            return completedAt
        case .failed(_, let failedAt):
            return failedAt
        case .queued, .downloading:
            return task.createdAt
        }
    }

    // MARK: - Management Actions

    private func task(at indexPath: IndexPath) -> DownloadTaskRecord? {
        guard sections.indices.contains(indexPath.section),
              sections[indexPath.section].tasks.indices.contains(indexPath.row) else {
            return nil
        }
        return sections[indexPath.section].tasks[indexPath.row]
    }

    private func anchorView(for indexPath: IndexPath) -> UIView {
        if let cell = tableView.cellForRow(at: indexPath) as? DownloadTaskCell {
            return cell.actionAnchorView
        }
        return tableView
    }

    private func confirmDelete(task: DownloadTaskRecord, sourceView: UIView) {
        let title = task.state.isCompleted || task.state.isFailed ? "删除视频" : "取消下载"
        let message = task.state.isCompleted
            ? "确定要删除「\(task.displayTitle)」及其本地视频文件吗？"
            : "确定要移除「\(task.displayTitle)」吗？"
        let alert = UIAlertController(title: title, message: message, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: title, style: .destructive) { [weak self] _ in
            self?.manager.removeTask(id: task.id)
        })
        configurePopover(alert, sourceView: sourceView)
        present(alert, animated: true)
    }

    private func presentFailedTaskActions(task: DownloadTaskRecord, reason: String, sourceView: UIView) {
        let alert = UIAlertController(
            title: "下载失败",
            message: "\(task.displayTitle)\n\(reason)",
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: "重试", style: .default) { [weak self] _ in
            self?.manager.retryTask(id: task.id)
        })
        alert.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
            self?.manager.removeTask(id: task.id)
        })
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        configurePopover(alert, sourceView: sourceView)
        present(alert, animated: true)
    }

    private func saveToPhotos(task: DownloadTaskRecord) {
        guard !isSavingToPhotos else { return }
        guard let fileURL = manager.localFileURL(for: task) else {
            presentAlert(title: "无法保存", message: "本地视频文件不存在。")
            return
        }

        isSavingToPhotos = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isSavingToPhotos = false }
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard self.viewIfLoaded?.window != nil, self.presentedViewController == nil else { return }
            guard status == .authorized || status == .limited else {
                let alert = UIAlertController(
                    title: "没有相册权限",
                    message: "请在系统设置中允许访问相册以保存视频。",
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: "取消", style: .cancel))
                alert.addAction(UIAlertAction(title: "前往设置", style: .default) { _ in
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                })
                self.present(alert, animated: true)
                return
            }

            let alert = UIAlertController(title: nil, message: nil, preferredStyle: .alert)
            do {
                try await PhotoVideoSaver.save(fileURL) { progress in
                    switch progress {
                    case .remuxing(let percent):
                        alert.title = "正在转换为 MP4"
                        alert.message = "正在封装视频 · \(percent)%"
                    case .transcoding(let percent):
                        alert.title = "正在转换为 MP4"
                        alert.message = "正在转码 · \(percent)%"
                    case .saving:
                        alert.title = "正在保存到相册"
                        alert.message = task.displayTitle
                    }
                    if self.viewIfLoaded?.window != nil, self.presentedViewController == nil {
                        self.present(alert, animated: true)
                    }
                }
                alert.title = "已保存到相册"
                alert.message = "「\(task.displayTitle)」已写入系统相册。"
            } catch {
                BgmDownload.logger.e("Failed to save video to Photos for task \(task.id)", error: error)
                alert.title = "保存到相册失败"
                alert.message = "无法转换或保存此视频，建议改用“保存到系统文件”。"
            }
            alert.addAction(UIAlertAction(title: "好", style: .default))
            if self.viewIfLoaded?.window != nil, self.presentedViewController == nil {
                self.present(alert, animated: true)
            }
        }
    }

    private func saveToFiles(task: DownloadTaskRecord, sourceView: UIView) {
        guard let fileURL = manager.localFileURL(for: task) else {
            presentAlert(title: "无法保存", message: "本地视频文件不存在。")
            return
        }
        guard let (tempDir, exportURL) = prepareFriendlyExportFile(for: task, sourceURL: fileURL) else {
            presentAlert(title: "导出失败", message: "无法准备导出文件。")
            return
        }
        cleanupPendingExport()
        pendingExportCleanupURL = tempDir

        let picker = UIDocumentPickerViewController(forExporting: [exportURL], asCopy: true)
        picker.delegate = self
        configurePopover(picker, sourceView: sourceView)
        present(picker, animated: true)
    }

    private func shareVideo(task: DownloadTaskRecord, sourceView: UIView) {
        guard let fileURL = manager.localFileURL(for: task) else {
            presentAlert(title: "无法分享", message: "本地视频文件不存在。")
            return
        }
        guard let (tempDir, exportURL) = prepareFriendlyExportFile(for: task, sourceURL: fileURL) else {
            presentAlert(title: "分享失败", message: "无法准备分享文件。")
            return
        }

        let activityVC = UIActivityViewController(activityItems: [exportURL], applicationActivities: nil)
        activityVC.completionWithItemsHandler = { _, _, _, _ in
            try? FileManager.default.removeItem(at: tempDir)
        }
        configurePopover(activityVC, sourceView: sourceView)
        present(activityVC, animated: true)
    }

    private func prepareFriendlyExportFile(for task: DownloadTaskRecord, sourceURL: URL) -> (tempDir: URL, fileURL: URL)? {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("BgmDownloadExport-\(UUID().uuidString)", isDirectory: true)
        let ext = sourceURL.pathExtension.isEmpty ? "mp4" : sourceURL.pathExtension
        let safeSeries = Self.sanitizeFileName(task.seriesTitle)
        let safeEpisode = Self.sanitizeFileName(task.episodeTitle)
        let fileName: String
        if !safeSeries.isEmpty && !safeEpisode.isEmpty {
            fileName = "\(safeSeries) - \(safeEpisode).\(ext)"
        } else if !safeEpisode.isEmpty {
            fileName = "\(safeEpisode).\(ext)"
        } else if !safeSeries.isEmpty {
            fileName = "\(safeSeries).\(ext)"
        } else {
            fileName = "\(task.id.uuidString).\(ext)"
        }
        let targetURL = tempDir.appendingPathComponent(fileName, isDirectory: false)

        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
            do {
                try fm.linkItem(at: sourceURL, to: targetURL)
            } catch {
                try fm.copyItem(at: sourceURL, to: targetURL)
            }
            return (tempDir, targetURL)
        } catch {
            try? fm.removeItem(at: tempDir)
            BgmDownload.logger.e("Failed to prepare friendly export file for task \(task.id)", error: error)
            return nil
        }
    }

    private func cleanupPendingExport() {
        if let pendingExportCleanupURL {
            try? FileManager.default.removeItem(at: pendingExportCleanupURL)
            self.pendingExportCleanupURL = nil
        }
    }

    private static func sanitizeFileName(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = raw.components(separatedBy: forbidden).joined(separator: "_")
        return cleaned.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }

    private func configurePopover(_ controller: UIViewController, sourceView: UIView) {
        if let popover = controller.popoverPresentationController {
            popover.sourceView = sourceView
            popover.sourceRect = sourceView.bounds
        }
    }

    private func presentAlert(title: String, message: String) {
        guard viewIfLoaded?.window != nil, presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }
}

// MARK: - UITableViewDataSource

extension DownloadListViewController: UITableViewDataSource {
    public func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard sections.indices.contains(section) else { return 0 }
        return sections[section].tasks.count
    }

    public func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard sections.indices.contains(section) else { return nil }
        return sections[section].category.displayName
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: DownloadTaskCell.reuseIdentifier,
            for: indexPath
        ) as? DownloadTaskCell,
              let record = task(at: indexPath) else {
            return UITableViewCell()
        }

        let callbacks = DownloadTaskCell.Callbacks(
            onCancel: { [weak self] in
                guard let self else { return }
                self.manager.cancelTask(id: record.id)
            },
            onRetry: { [weak self] in
                guard let self else { return }
                self.manager.retryTask(id: record.id)
            },
            onDelete: { [weak self] in
                guard let self else { return }
                self.confirmDelete(task: record, sourceView: self.anchorView(for: indexPath))
            },
            onSaveToPhotos: { [weak self] in
                self?.saveToPhotos(task: record)
            },
            onSaveToFiles: { [weak self] in
                guard let self else { return }
                self.saveToFiles(task: record, sourceView: self.anchorView(for: indexPath))
            },
            onShare: { [weak self] in
                guard let self else { return }
                self.shareVideo(task: record, sourceView: self.anchorView(for: indexPath))
            }
        )
        cell.configure(with: record, callbacks: callbacks)
        return cell
    }
}

// MARK: - UITableViewDelegate

extension DownloadListViewController: UITableViewDelegate {
    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let record = task(at: indexPath) else { return }

        switch record.state {
        case .completed:
            guard let fileURL = manager.localFileURL(for: record) else {
                presentAlert(title: "无法播放", message: "本地视频文件不存在。")
                return
            }
            onPlayVideo?(record, fileURL)
        case .failed(let reason, _):
            presentFailedTaskActions(task: record, reason: reason, sourceView: anchorView(for: indexPath))
        case .queued, .downloading:
            break
        }
    }

    public func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard let record = task(at: indexPath) else { return nil }
        let title = record.state.isCompleted || record.state.isFailed ? "删除" : "取消"
        let deleteAction = UIContextualAction(style: .destructive, title: title) { [weak self] _, _, completion in
            self?.manager.removeTask(id: record.id)
            completion(true)
        }
        return UISwipeActionsConfiguration(actions: [deleteAction])
    }

    public func tableView(
        _ tableView: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let record = task(at: indexPath) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            switch record.state {
            case .completed:
                return UIMenu(children: [
                    UIAction(title: "保存到相册", image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in
                        self?.saveToPhotos(task: record)
                    },
                    UIAction(title: "保存到系统文件", image: UIImage(systemName: "folder")) { [weak self] _ in
                        guard let self else { return }
                        self.saveToFiles(task: record, sourceView: self.anchorView(for: indexPath))
                    },
                    UIAction(title: "分享", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
                        guard let self else { return }
                        self.shareVideo(task: record, sourceView: self.anchorView(for: indexPath))
                    },
                    UIAction(title: "删除", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                        guard let self else { return }
                        self.confirmDelete(task: record, sourceView: self.anchorView(for: indexPath))
                    },
                ])
            case .failed:
                return UIMenu(children: [
                    UIAction(title: "重试", image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
                        self?.manager.retryTask(id: record.id)
                    },
                    UIAction(title: "删除", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                        self?.manager.removeTask(id: record.id)
                    },
                ])
            case .queued, .downloading:
                return UIMenu(children: [
                    UIAction(title: "取消下载", image: UIImage(systemName: "xmark.circle"), attributes: .destructive) { [weak self] _ in
                        self?.manager.cancelTask(id: record.id)
                    },
                ])
            }
        }
    }
}

// MARK: - UIDocumentPickerDelegate

extension DownloadListViewController: UIDocumentPickerDelegate {
    public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        cleanupPendingExport()
    }

    public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        cleanupPendingExport()
    }
}
#endif
