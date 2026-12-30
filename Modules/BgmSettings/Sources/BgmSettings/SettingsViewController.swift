// BgmSettings
// Basic app information, update check, official website entry, and log settings.

#if canImport(UIKit)
import BgmCore
import BgmLogger
import UIKit

public final class SettingsViewController: UITableViewController {
    /// Host-provided entry points for the import/export feature.
    ///
    /// `BgmSettings` deliberately does not depend on the import/export module; the App target
    /// wires these closures to the real coordinator and leaves them `nil` when unavailable.
    public struct ImportExportActions {
        public let onExport: () -> Void
        public let onImport: () -> Void

        public init(onExport: @escaping () -> Void, onImport: @escaping () -> Void) {
            self.onExport = onExport
            self.onImport = onImport
        }
    }

    /// Host-provided entry points for miscellaneous tools.
    ///
    /// `BgmSettings` deliberately does not depend on feature modules; the App target
    /// wires these closures and leaves them `nil` when unavailable.
    public struct MiscActions {
        public let onOpenURLRewrite: (() -> Void)?
        public let onClearWebViewCache: (() async throws -> Void)?

        public init(
            onOpenURLRewrite: (() -> Void)? = nil,
            onClearWebViewCache: (() async throws -> Void)? = nil
        ) {
            self.onOpenURLRewrite = onOpenURLRewrite
            self.onClearWebViewCache = onClearWebViewCache
        }
    }

    private enum Section: Int, CaseIterable {
        case about
        case importExport
        case updates
        case playback
        case misc
        case logs
        case openSource

        var title: String {
            switch self {
            case .about: return "关于应用"
            case .importExport: return "导入导出"
            case .updates: return "更新"
            case .playback: return "播放与下载"
            case .misc: return "杂项"
            case .logs: return "日志"
            case .openSource: return "开源"
            }
        }
    }

    private enum PlaybackRow: Int, CaseIterable {
        case longPressPlaybackRate
        case doubleTapSeekDuration
        case maxConcurrentDownloads

        var title: String {
            switch self {
            case .longPressPlaybackRate: return "长按播放倍速"
            case .doubleTapSeekDuration: return "双击快进时长"
            case .maxConcurrentDownloads: return "同时下载视频数"
            }
        }

        var symbolName: String {
            switch self {
            case .longPressPlaybackRate: return "speedometer"
            case .doubleTapSeekDuration: return "goforward"
            case .maxConcurrentDownloads: return "arrow.down.circle"
            }
        }

        var accessibilityHint: String {
            switch self {
            case .longPressPlaybackRate: return "选择长按视频时的临时播放倍速"
            case .doubleTapSeekDuration: return "选择双击视频左右两侧时的快进或快退时长"
            case .maxConcurrentDownloads: return "选择同时下载的视频数量上限"
            }
        }
    }

    private enum UpdateRow: Int, CaseIterable {
        case checkForUpdate
        case autoCheckUpdate
        case checkModuleUpdates

        var title: String {
            switch self {
            case .checkForUpdate: return "检查更新"
            case .autoCheckUpdate: return "自动检查更新"
            case .checkModuleUpdates: return "检查模块更新"
            }
        }

        var symbolName: String {
            switch self {
            case .checkForUpdate: return "arrow.triangle.2.circlepath"
            case .autoCheckUpdate: return "arrow.down.circle"
            case .checkModuleUpdates: return "shippingbox"
            }
        }
    }

    private enum MiscRow: Int, CaseIterable {
        case urlRewrite
        case clearWebViewCache

        var title: String {
            switch self {
            case .urlRewrite: return "URL 重写"
            case .clearWebViewCache: return "清理 WebView 缓存"
            }
        }

        var symbolName: String {
            switch self {
            case .urlRewrite: return "arrow.triangle.swap"
            case .clearWebViewCache: return "trash"
            }
        }
    }

    private enum AboutRow: Int, CaseIterable {
        case version
        case website

        var title: String {
            switch self {
            case .version: return "应用版本"
            case .website: return "官方网站"
            }
        }

        var symbolName: String {
            switch self {
            case .version: return "info.circle"
            case .website: return "globe"
            }
        }
    }

    private enum LogsRow: Int, CaseIterable {
        case enableLogging
        case viewLogs
        case retention

        var title: String {
            switch self {
            case .enableLogging: return "启用日志"
            case .viewLogs: return "查看日志"
            case .retention: return "日志保留"
            }
        }

        var symbolName: String {
            switch self {
            case .enableLogging: return "square.and.pencil"
            case .viewLogs: return "doc.text.magnifyingglass"
            case .retention: return "clock"
            }
        }
    }

    private enum ImportExportRow: Int, CaseIterable {
        case export
        case importData

        var title: String {
            switch self {
            case .export: return "导出数据"
            case .importData: return "导入数据"
            }
        }

        var detail: String {
            switch self {
            case .export: return "个人配置和搜索源模块"
            case .importData: return "恢复导出的压缩包"
            }
        }

        var symbolName: String {
            switch self {
            case .export: return "square.and.arrow.up"
            case .importData: return "square.and.arrow.down"
            }
        }
    }

    private enum OpenSourceRow: Int, CaseIterable {
        case github
        case licenses

        var title: String {
            switch self {
            case .github: return "前往 GitHub 主页"
            case .licenses: return "开源许可证"
            }
        }

        var symbolName: String {
            switch self {
            case .github: return "link.circle"
            case .licenses: return "curlybraces"
            }
        }
    }

    private static let logger = BgmLogger.module("BgmSettings")
    private static let githubURL = URL(string: "https://github.com/MSTAT-Lseng/bgm_downloader_v6i")!

    private let officialWebsiteURL: URL
    private let versionDescription: String
    private let currentVersion: String?
    private let currentBuild: Int?
    private let logStore: LogFileStore
    private let importExportActions: ImportExportActions?
    private let miscActions: MiscActions?
    private let updateClient: AppUpdateClient
    private let updatePreferences: AppUpdatePreferences
    private let playbackPreferences: PlaybackPreferences

    /// `true` while an update check request is in flight.
    private var isCheckingUpdate = false
    /// `true` while global WebView cache cleanup is in flight.
    private var isClearingWebViewCache = false
    private var playbackPreferencesObserver: NSObjectProtocol?

    /// Sections actually shown; optional groups appear only when the host supplies actions.
    private var visibleSections: [Section] {
        Section.allCases.filter { section in
            switch section {
            case .importExport: return importExportActions != nil
            case .misc: return !visibleMiscRows.isEmpty
            case .about, .updates, .playback, .logs, .openSource: return true
            }
        }
    }

    /// Rows actually shown in the `杂项` group; host-supplied actions toggle their rows.
    private var visibleMiscRows: [MiscRow] {
        MiscRow.allCases.filter { row in
            switch row {
            case .urlRewrite: return miscActions?.onOpenURLRewrite != nil
            case .clearWebViewCache: return miscActions?.onClearWebViewCache != nil
            }
        }
    }

    public init(
        officialWebsiteURL: URL,
        bundle: Bundle = .main,
        logStore: LogFileStore = .shared,
        importExportActions: ImportExportActions? = nil,
        miscActions: MiscActions? = nil,
        updateClient: AppUpdateClient = AppUpdateClient(),
        updatePreferences: AppUpdatePreferences = .shared,
        playbackPreferences: PlaybackPreferences = .shared
    ) {
        self.officialWebsiteURL = officialWebsiteURL
        self.logStore = logStore
        self.importExportActions = importExportActions
        self.miscActions = miscActions
        self.updateClient = updateClient
        self.updatePreferences = updatePreferences
        self.playbackPreferences = playbackPreferences

        let version = InstalledAppVersion.versionString(in: bundle)
        let build = InstalledAppVersion.buildString(in: bundle)
        currentVersion = version
        currentBuild = InstalledAppVersion.buildNumber(in: bundle)
        switch (version, build) {
        case let (version?, build?):
            versionDescription = "\(version)（\(build)）"
        case let (version?, nil):
            versionDescription = version
        case let (nil, build?):
            versionDescription = "构建 \(build)"
        case (nil, nil):
            versionDescription = "未知版本"
        }

        super.init(style: .insetGrouped)
        title = "设置"
        navigationItem.backButtonDisplayMode = .minimal
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let playbackPreferencesObserver {
            NotificationCenter.default.removeObserver(playbackPreferencesObserver)
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 64
        tableView.delaysContentTouches = false
        playbackPreferencesObserver = NotificationCenter.default.addObserver(
            forName: PlaybackPreferences.didChangeNotification,
            object: playbackPreferences,
            queue: .main
        ) { [weak self] _ in
            self?.syncPlaybackRowsFromPreferences()
        }
        Self.logger.v("SettingsViewController loaded (version=\(versionDescription))")
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tableView.reloadData()
    }

    public override func numberOfSections(in tableView: UITableView) -> Int {
        visibleSections.count
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard visibleSections.indices.contains(section) else { return 0 }
        let kind = visibleSections[section]
        switch kind {
        case .about: return AboutRow.allCases.count
        case .importExport: return ImportExportRow.allCases.count
        case .updates: return UpdateRow.allCases.count
        case .playback: return PlaybackRow.allCases.count
        case .misc: return visibleMiscRows.count
        case .logs: return LogsRow.allCases.count
        case .openSource: return OpenSourceRow.allCases.count
        }
    }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard visibleSections.indices.contains(section) else { return nil }
        return visibleSections[section].title
    }

    public override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        guard visibleSections.indices.contains(indexPath.section) else {
            return UITableViewCell()
        }
        let sectionKind = visibleSections[indexPath.section]

        if sectionKind == .playback,
           let row = PlaybackRow(rawValue: indexPath.row) {
            let cell = tableView.dequeueReusableCell(withIdentifier: PlaybackOptionCell.reuseIdentifier)
                as? PlaybackOptionCell ?? PlaybackOptionCell()
            switch row {
            case .longPressPlaybackRate:
                let current = playbackPreferences.longPressPlaybackRate
                let menuElement = UIDeferredMenuElement.uncached { [weak self] completion in
                    guard let self else {
                        completion([])
                        return
                    }
                    let selected = self.playbackPreferences.longPressPlaybackRate
                    let actions = LongPressPlaybackRate.allCases.map { option in
                        UIAction(title: option.displayTitle, state: option == selected ? .on : .off) { [weak self] _ in
                            guard let self else { return }
                            self.playbackPreferences.setLongPressPlaybackRate(option)
                            Self.logger.i("Long-press playback rate set to \(option.displayTitle) from Settings")
                            self.updatePlaybackRowValue(row, value: option.displayTitle)
                        }
                    }
                    completion(actions)
                }
                cell.configure(
                    title: row.title,
                    symbolName: row.symbolName,
                    value: current.displayTitle,
                    accessibilityHint: row.accessibilityHint,
                    menu: UIMenu(title: row.title, children: [menuElement])
                )
            case .doubleTapSeekDuration:
                let current = playbackPreferences.doubleTapSeekDuration
                let menuElement = UIDeferredMenuElement.uncached { [weak self] completion in
                    guard let self else {
                        completion([])
                        return
                    }
                    let selected = self.playbackPreferences.doubleTapSeekDuration
                    let actions = DoubleTapSeekDuration.allCases.map { option in
                        UIAction(title: option.displayTitle, state: option == selected ? .on : .off) { [weak self] _ in
                            guard let self else { return }
                            self.playbackPreferences.setDoubleTapSeekDuration(option)
                            Self.logger.i("Double-tap seek duration set to \(option.displayTitle) from Settings")
                            self.updatePlaybackRowValue(row, value: option.displayTitle)
                        }
                    }
                    completion(actions)
                }
                cell.configure(
                    title: row.title,
                    symbolName: row.symbolName,
                    value: current.displayTitle,
                    accessibilityHint: row.accessibilityHint,
                    menu: UIMenu(title: row.title, children: [menuElement])
                )
            case .maxConcurrentDownloads:
                let current = playbackPreferences.maxConcurrentDownloads
                let menuElement = UIDeferredMenuElement.uncached { [weak self] completion in
                    guard let self else {
                        completion([])
                        return
                    }
                    let selected = self.playbackPreferences.maxConcurrentDownloads
                    let actions = ConcurrentDownloadLimit.allCases.map { option in
                        UIAction(title: option.displayTitle, state: option == selected ? .on : .off) { [weak self] _ in
                            guard let self else { return }
                            self.playbackPreferences.setMaxConcurrentDownloads(option)
                            Self.logger.i("Max concurrent downloads set to \(option.displayTitle) from Settings")
                            self.updatePlaybackRowValue(row, value: option.displayTitle)
                        }
                    }
                    completion(actions)
                }
                cell.configure(
                    title: row.title,
                    symbolName: row.symbolName,
                    value: current.displayTitle,
                    accessibilityHint: row.accessibilityHint,
                    menu: UIMenu(title: row.title, children: [menuElement])
                )
            }
            return cell
        }

        if sectionKind == .logs,
           LogsRow(rawValue: indexPath.row) == .retention {
            let cell = tableView.dequeueReusableCell(withIdentifier: LogRetentionCell.reuseIdentifier)
                as? LogRetentionCell ?? LogRetentionCell()
            let isEnabled = logStore.isLoggingEnabled
            cell.configure(hours: logStore.retentionPolicy.maxAgeHours, isEnabled: isEnabled) { [weak self] hours in
                self?.logStore.setRetentionHours(hours)
            }
            return cell
        }
        let isLogRow = sectionKind == .logs
        let reuseIdentifier = isLogRow ? "LogSettingsCell" : "SettingsCell"
        let cell = tableView.dequeueReusableCell(withIdentifier: reuseIdentifier) ?? {
            let cell = UITableViewCell(style: .subtitle, reuseIdentifier: reuseIdentifier)
            if isLogRow {
                cell.contentView.heightAnchor.constraint(
                    greaterThanOrEqualToConstant: LogRetentionCell.minimumRowHeight
                ).isActive = true
            }
            return cell
        }()
        // Cells are shared across sections, so drop any accessory left by a previous row.
        cell.accessoryView = nil
        let section = sectionKind

        var content = cell.defaultContentConfiguration()
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        content.textProperties.numberOfLines = 0
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .subheadline)
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.numberOfLines = 0
        content.imageProperties.tintColor = .systemBlue

        switch section {
        case .about:
            guard let row = AboutRow(rawValue: indexPath.row) else { return cell }
            content.text = row.title
            content.image = UIImage(systemName: row.symbolName)

            content.secondaryText = row == .version ? versionDescription : nil
            cell.contentConfiguration = content
            cell.accessoryType = row == .website ? .disclosureIndicator : .none
            cell.selectionStyle = row == .website ? .default : .none
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = row.title
            cell.accessibilityValue = content.secondaryText
            switch row {
            case .website:
                cell.accessibilityTraits = .link
                cell.accessibilityHint = "在浏览器中打开官方网站"
            case .version:
                cell.accessibilityTraits = .staticText
                cell.accessibilityHint = nil
            }

        case .importExport:
            guard let row = ImportExportRow(rawValue: indexPath.row) else { return cell }
            content.text = row.title
            content.secondaryText = row.detail
            content.image = UIImage(systemName: row.symbolName)
            cell.contentConfiguration = content
            cell.accessoryType = .none
            cell.selectionStyle = .default
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = row.title
            cell.accessibilityValue = row.detail
            cell.accessibilityTraits = .button
            cell.accessibilityHint = row == .export ? "生成压缩包并分享或保存" : "从文件选择导入"

        case .updates:
            guard let row = UpdateRow(rawValue: indexPath.row) else { return cell }
            content.text = row.title
            content.image = UIImage(systemName: row.symbolName)
            content.secondaryText = row == .checkForUpdate && isCheckingUpdate ? "正在检查…" : nil
            cell.contentConfiguration = content
            cell.accessoryType = .none

            switch row {
            case .checkForUpdate:
                cell.selectionStyle = .default
                cell.isAccessibilityElement = true
                cell.accessibilityLabel = row.title
                cell.accessibilityValue = content.secondaryText
                cell.accessibilityTraits = isCheckingUpdate ? [.button, .notEnabled] : .button
                cell.accessibilityHint = "连接服务器查询是否有新版本"
            case .autoCheckUpdate, .checkModuleUpdates:
                cell.selectionStyle = .none
                cell.isAccessibilityElement = false

                let toggle = UISwitch()
                toggle.accessibilityLabel = row.title
                if row == .checkModuleUpdates {
                    toggle.isOn = updatePreferences.isModuleCheckEnabled
                    toggle.accessibilityHint = "开启后每次启动检查最多五个搜索源的更新和新增推荐模块"
                    toggle.addTarget(self, action: #selector(handleModuleCheckSwitchChanged(_:)), for: .valueChanged)
                } else {
                    toggle.isOn = updatePreferences.isAutoCheckEnabled
                    toggle.accessibilityHint = "开启后每次启动检查一次应用更新"
                    toggle.addTarget(self, action: #selector(handleAutoCheckSwitchChanged(_:)), for: .valueChanged)
                }
                cell.accessoryView = toggle
            }

        case .playback:
            break

        case .misc:
            guard visibleMiscRows.indices.contains(indexPath.row) else { return cell }
            let row = visibleMiscRows[indexPath.row]
            content.text = row.title
            content.image = UIImage(systemName: row.symbolName)
            cell.contentConfiguration = content

            switch row {
            case .urlRewrite:
                cell.accessoryType = .disclosureIndicator
                cell.selectionStyle = .default
                cell.isAccessibilityElement = true
                cell.accessibilityLabel = row.title
                cell.accessibilityValue = nil
                cell.accessibilityTraits = .button
                cell.accessibilityHint = "管理 URL 重写规则"
            case .clearWebViewCache:
                content.secondaryText = isClearingWebViewCache ? "正在清理…" : nil
                cell.contentConfiguration = content
                cell.accessoryType = .none
                cell.selectionStyle = isClearingWebViewCache ? .none : .default
                cell.isAccessibilityElement = true
                cell.accessibilityLabel = row.title
                cell.accessibilityValue = content.secondaryText
                cell.accessibilityTraits = isClearingWebViewCache ? [.button, .notEnabled] : .button
                cell.accessibilityHint = "清理全局 WebView 缓存与网页存储数据"
            }

        case .logs:
            guard let row = LogsRow(rawValue: indexPath.row) else { return cell }
            let isLoggingEnabled = logStore.isLoggingEnabled

            if row == .enableLogging {
                let content = LogRowContent.configuration(
                    title: row.title, symbolName: row.symbolName
                )
                cell.contentConfiguration = content
                cell.accessoryType = .none
                cell.selectionStyle = .none

                let toggle = UISwitch()
                toggle.isOn = isLoggingEnabled
                toggle.accessibilityLabel = row.title
                toggle.addTarget(self, action: #selector(handleLoggingSwitchChanged(_:)), for: .valueChanged)
                cell.accessoryView = toggle
                cell.isAccessibilityElement = false
                return cell
            }

            cell.accessoryView = nil
            cell.contentConfiguration = LogRowContent.configuration(
                title: row.title,
                symbolName: row.symbolName,
                isEnabled: isLoggingEnabled
            )
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = isLoggingEnabled ? .default : .none
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = row.title
            cell.accessibilityValue = nil
            cell.accessibilityTraits = isLoggingEnabled ? .button : [.button, .notEnabled]
            cell.accessibilityHint = isLoggingEnabled ? "打开应用日志查看器" : "请先开启日志"

        case .openSource:
            guard let row = OpenSourceRow(rawValue: indexPath.row) else { return cell }
            content.text = row.title
            content.image = UIImage(systemName: row.symbolName)
            cell.contentConfiguration = content
            cell.accessoryType = row == .licenses ? .disclosureIndicator : .none
            cell.selectionStyle = .default
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = row.title
            cell.accessibilityValue = nil
            cell.accessibilityTraits = row == .github ? .link : .button
            cell.accessibilityHint = row == .github ? "在浏览器中打开 GitHub 主页" : "查看开源许可证"
        }

        return cell
    }

    public override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        guard visibleSections.indices.contains(indexPath.section) else { return nil }
        let section = visibleSections[indexPath.section]
        switch section {
        case .about:
            return AboutRow(rawValue: indexPath.row) == .website ? indexPath : nil
        case .importExport:
            return indexPath
        case .updates:
            return UpdateRow(rawValue: indexPath.row) == .checkForUpdate && !isCheckingUpdate ? indexPath : nil
        case .playback:
            return nil
        case .misc:
            guard visibleMiscRows.indices.contains(indexPath.row) else { return nil }
            let row = visibleMiscRows[indexPath.row]
            switch row {
            case .urlRewrite:
                return indexPath
            case .clearWebViewCache:
                return isClearingWebViewCache ? nil : indexPath
            }
        case .logs:
            guard let row = LogsRow(rawValue: indexPath.row) else { return nil }
            switch row {
            case .enableLogging, .retention:
                return nil
            case .viewLogs:
                return logStore.isLoggingEnabled ? indexPath : nil
            }
        case .openSource:
            return indexPath
        }
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard visibleSections.indices.contains(indexPath.section) else { return }
        let section = visibleSections[indexPath.section]

        switch section {
        case .about:
            guard let row = AboutRow(rawValue: indexPath.row) else { return }
            switch row {
            case .version:
                return
            case .website:
                Self.logger.i("Opening official website: \(officialWebsiteURL.absoluteString)")
                UIApplication.shared.open(officialWebsiteURL, options: [:]) { [weak self] success in
                    if !success {
                        Self.logger.e("Failed to open official website: \(self?.officialWebsiteURL.absoluteString ?? "")")
                    }
                    guard !success, let self,
                          self.viewIfLoaded?.window != nil,
                          self.presentedViewController == nil else { return }
                    let alert = UIAlertController(
                        title: "无法打开网站",
                        message: "请稍后重试。",
                        preferredStyle: .alert
                    )
                    alert.addAction(UIAlertAction(title: "好", style: .default))
                    self.present(alert, animated: true)
                }
            }

        case .importExport:
            guard let row = ImportExportRow(rawValue: indexPath.row),
                  let actions = importExportActions else { return }
            switch row {
            case .export:
                Self.logger.i("Starting data export from Settings")
                actions.onExport()
            case .importData:
                Self.logger.i("Starting data import from Settings")
                actions.onImport()
            }

        case .updates:
            guard UpdateRow(rawValue: indexPath.row) == .checkForUpdate else { return }
            checkForUpdate()

        case .playback:
            break

        case .misc:
            guard visibleMiscRows.indices.contains(indexPath.row) else { return }
            let row = visibleMiscRows[indexPath.row]
            switch row {
            case .urlRewrite:
                guard let onOpenURLRewrite = miscActions?.onOpenURLRewrite else { return }
                Self.logger.i("Opening URL rewrite manager from Settings")
                onOpenURLRewrite()
            case .clearWebViewCache:
                confirmClearWebViewCache(from: indexPath)
            }

        case .logs:
            guard let row = LogsRow(rawValue: indexPath.row) else { return }
            switch row {
            case .enableLogging:
                break
            case .viewLogs:
                guard logStore.isLoggingEnabled else { return }
                Self.logger.i("Opening log viewer from Settings")
                let logViewer = LogViewerViewController(store: logStore)
                navigationController?.pushViewController(logViewer, animated: true)
            case .retention:
                break
            }

        case .openSource:
            guard let row = OpenSourceRow(rawValue: indexPath.row) else { return }
            switch row {
            case .github:
                Self.logger.i("Opening GitHub homepage from Settings")
                UIApplication.shared.open(Self.githubURL, options: [:]) { [weak self] success in
                    if !success {
                        Self.logger.e("Failed to open GitHub homepage")
                    }
                    guard !success, let self,
                          self.viewIfLoaded?.window != nil,
                          self.presentedViewController == nil else { return }
                    let alert = UIAlertController(
                        title: "无法打开网页",
                        message: "请稍后重试。",
                        preferredStyle: .alert
                    )
                    alert.addAction(UIAlertAction(title: "好", style: .default))
                    self.present(alert, animated: true)
                }
            case .licenses:
                Self.logger.i("Opening open source licenses from Settings")
                navigationController?.pushViewController(
                    OpenSourceLicensesViewController(),
                    animated: true
                )
            }
        }
    }

    // MARK: - Update check

    private func checkForUpdate() {
        guard !isCheckingUpdate else { return }
        guard let currentVersion else {
            presentUpdateAlert(title: "无法检查更新", message: "无法识别当前应用版本。")
            return
        }

        isCheckingUpdate = true
        reloadUpdatesRow()
        let client = updateClient
        let currentBuild = self.currentBuild

        Task { @MainActor [weak self] in
            let result: Result<AppUpdateCheckResult, Error>
            do {
                let value = try await client.checkForUpdate(
                    currentVersion: currentVersion,
                    currentBuild: currentBuild
                )
                result = .success(value)
            } catch is CancellationError {
                self?.isCheckingUpdate = false
                self?.reloadUpdatesRow()
                return
            } catch {
                result = .failure(error)
            }

            guard let self else { return }
            self.isCheckingUpdate = false
            self.reloadUpdatesRow()
            guard self.viewIfLoaded?.window != nil, self.presentedViewController == nil else { return }

            switch result {
            case .success(.upToDate(let manifest)):
                self.presentUpdateAlert(
                    title: "已是最新版本",
                    message: "当前版本 \(self.versionDescription)，服务器最新版本 \(manifest.version)。"
                )
            case .success(.updateAvailable(let manifest)):
                self.present(AppUpdateAlert.updateAvailable(manifest, presenter: self), animated: true)
            case .failure(let error):
                Self.logger.e("App update check failed", error: error)
                self.presentUpdateAlert(
                    title: "检查更新失败",
                    message: (error as? LocalizedError)?.errorDescription
                        ?? "无法连接更新服务器，请稍后重试。"
                )
            }
        }
    }

    private func presentUpdateAlert(title: String, message: String) {
        guard viewIfLoaded?.window != nil, presentedViewController == nil else { return }
        present(AppUpdateAlert.simple(title: title, message: message), animated: true)
    }

    private func reloadUpdatesRow() {
        guard viewIfLoaded != nil,
              let section = visibleSections.firstIndex(of: .updates) else { return }
        let indexPath = IndexPath(row: UpdateRow.checkForUpdate.rawValue, section: section)
        tableView.reloadRows(at: [indexPath], with: .none)
    }

    private func updatePlaybackRowValue(_ row: PlaybackRow, value: String) {
        guard viewIfLoaded != nil,
              let section = visibleSections.firstIndex(of: .playback) else { return }
        let indexPath = IndexPath(row: row.rawValue, section: section)
        (tableView.cellForRow(at: indexPath) as? PlaybackOptionCell)?.updateValue(value)
    }

    private func syncPlaybackRowsFromPreferences() {
        updatePlaybackRowValue(.longPressPlaybackRate, value: playbackPreferences.longPressPlaybackRate.displayTitle)
        updatePlaybackRowValue(.doubleTapSeekDuration, value: playbackPreferences.doubleTapSeekDuration.displayTitle)
        updatePlaybackRowValue(.maxConcurrentDownloads, value: playbackPreferences.maxConcurrentDownloads.displayTitle)
    }

    // MARK: - WebView cache cleanup

    private func confirmClearWebViewCache(from indexPath: IndexPath) {
        guard !isClearingWebViewCache,
              miscActions?.onClearWebViewCache != nil,
              presentedViewController == nil else { return }
        let alert = UIAlertController(
            title: "清理 WebView 缓存",
            message: "确定要清理全局 WebView 缓存吗？将清除网页 Cookie、登录状态及本地存储，不影响应用内其他数据。",
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "清理", style: .destructive) { [weak self] _ in
            self?.performClearWebViewCache()
        })
        if let popover = alert.popoverPresentationController {
            popover.sourceView = tableView
            popover.sourceRect = tableView.rectForRow(at: indexPath)
        }
        present(alert, animated: true)
    }

    private func performClearWebViewCache() {
        guard !isClearingWebViewCache,
              let onClear = miscActions?.onClearWebViewCache else { return }
        isClearingWebViewCache = true
        reloadClearWebViewCacheRow()

        Task { @MainActor [weak self] in
            let failure: Error?
            do {
                try await onClear()
                failure = nil
            } catch {
                failure = error
            }

            guard let self else { return }
            self.isClearingWebViewCache = false
            self.reloadClearWebViewCacheRow()
            if let failure {
                Self.logger.e("Failed to clear global WebView cache from Settings", error: failure)
                if self.viewIfLoaded?.window != nil, self.presentedViewController == nil {
                    self.presentUpdateAlert(title: "清理失败", message: failure.localizedDescription)
                }
            } else {
                Self.logger.i("Cleared global WebView cache from Settings")
                if self.viewIfLoaded?.window != nil, self.presentedViewController == nil {
                    self.presentUpdateAlert(title: "已清理", message: "全局 WebView 缓存已清理。")
                }
            }
        }
    }

    private func reloadClearWebViewCacheRow() {
        guard viewIfLoaded != nil,
              let miscIndex = visibleSections.firstIndex(of: .misc),
              let rowIndex = visibleMiscRows.firstIndex(of: .clearWebViewCache) else { return }
        tableView.reloadRows(at: [IndexPath(row: rowIndex, section: miscIndex)], with: .none)
    }

    @objc private func handleAutoCheckSwitchChanged(_ sender: UISwitch) {
        updatePreferences.setAutoCheckEnabled(sender.isOn)
        Self.logger.i("Automatic update check \(sender.isOn ? "enabled" : "disabled") from Settings")
    }

    @objc private func handleModuleCheckSwitchChanged(_ sender: UISwitch) {
        updatePreferences.setModuleCheckEnabled(sender.isOn)
        Self.logger.i("Module update check \(sender.isOn ? "enabled" : "disabled") from Settings")
    }

    @objc private func handleLoggingSwitchChanged(_ sender: UISwitch) {
        let targetState = sender.isOn
        do {
            try logStore.setLoggingEnabled(targetState)
        } catch {
            sender.setOn(!targetState, animated: true)
            let alert = UIAlertController(
                title: "操作失败",
                message: "无法更新日志开关，请稍后重试。",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "好", style: .default))
            present(alert, animated: true)
            return
        }

        if !targetState {
            Self.logger.i("Logging disabled from Settings; existing logs removed")
        }
        if let logsIndex = visibleSections.firstIndex(of: .logs) {
            tableView.reloadSections(IndexSet(integer: logsIndex), with: .none)
        }
    }
}

private enum LogRowContent {
    static func configuration(
        title: String,
        symbolName: String,
        isEnabled: Bool = true
    ) -> UIListContentConfiguration {
        var content = UIListContentConfiguration.subtitleCell()
        content.text = title
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        content.textProperties.numberOfLines = 0
        content.textProperties.color = isEnabled ? .label : .secondaryLabel
        content.image = UIImage(systemName: symbolName)
        content.imageProperties.tintColor = isEnabled ? .systemBlue : .tertiaryLabel
        content.imageProperties.reservedLayoutSize = CGSize(width: 30, height: 0)
        return content
    }
}

private final class LogRetentionCell: UITableViewCell {
    static let reuseIdentifier = "LogRetentionCell"
    static let minimumRowHeight: CGFloat = 56

    private let titleContentView: UIListContentView
    private let valueLabel = UILabel()
    private let hourUnitLabel = UILabel()
    private let decreaseButton = RetentionStepperButton(symbolName: "minus", accessibilityLabel: "减少日志保留")
    private let increaseButton = RetentionStepperButton(symbolName: "plus", accessibilityLabel: "增加日志保留")
    private let rowStack = UIStackView()
    private let hapticGenerator = UIImpactFeedbackGenerator(style: .light)
    private var hours = 1
    private var isRowEnabled = true
    private var onChange: ((Int) -> Void)?

    init() {
        var titleContent = LogRowContent.configuration(title: "日志保留", symbolName: "clock")
        // The surrounding row already supplies the cell's layout margins.
        titleContent.directionalLayoutMargins = .zero
        let titleContentView = UIListContentView(configuration: titleContent)
        self.titleContentView = titleContentView

        super.init(style: .default, reuseIdentifier: Self.reuseIdentifier)
        selectionStyle = .none
        isAccessibilityElement = false

        valueLabel.font = .preferredFont(forTextStyle: .body)
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.numberOfLines = 0
        valueLabel.textAlignment = .center
        valueLabel.textColor = .label
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)

        hourUnitLabel.text = "小时"
        hourUnitLabel.font = .preferredFont(forTextStyle: .body)
        hourUnitLabel.adjustsFontForContentSizeCategory = true
        hourUnitLabel.textColor = .label
        // The value label already exposes "N 小时" to VoiceOver; avoid reading the unit twice.
        hourUnitLabel.isAccessibilityElement = false
        hourUnitLabel.setContentHuggingPriority(.required, for: .horizontal)

        decreaseButton.addTarget(self, action: #selector(prepareHaptics), for: .touchDown)
        increaseButton.addTarget(self, action: #selector(prepareHaptics), for: .touchDown)
        decreaseButton.addTarget(self, action: #selector(decreaseHours), for: .touchUpInside)
        increaseButton.addTarget(self, action: #selector(increaseHours), for: .touchUpInside)

        let controlStack = UIStackView(arrangedSubviews: [
            decreaseButton, valueLabel, hourUnitLabel, increaseButton
        ])
        controlStack.alignment = .center
        controlStack.spacing = 13
        controlStack.setCustomSpacing(4, after: valueLabel)
        controlStack.translatesAutoresizingMaskIntoConstraints = false

        // Let the container absorb spare row width, keeping the number snug to its content.
        let controlContainer = UIView()
        controlContainer.addSubview(controlStack)
        NSLayoutConstraint.activate([
            controlStack.leadingAnchor.constraint(greaterThanOrEqualTo: controlContainer.leadingAnchor),
            controlStack.trailingAnchor.constraint(equalTo: controlContainer.trailingAnchor),
            controlStack.topAnchor.constraint(equalTo: controlContainer.topAnchor),
            controlStack.bottomAnchor.constraint(equalTo: controlContainer.bottomAnchor),
        ])

        rowStack.addArrangedSubview(titleContentView)
        rowStack.addArrangedSubview(controlContainer)
        rowStack.spacing = 12
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(rowStack)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumRowHeight),
            rowStack.topAnchor.constraint(equalTo: contentView.topAnchor),
            rowStack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            rowStack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            rowStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
        updateLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateLayout()
    }

    func configure(hours: Int, isEnabled: Bool, onChange: @escaping (Int) -> Void) {
        self.hours = hours
        self.isRowEnabled = isEnabled
        self.onChange = onChange
        updateValue()
    }

    private func updateLayout() {
        let usesLargeText = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        rowStack.axis = usesLargeText ? .vertical : .horizontal
        rowStack.alignment = usesLargeText ? .fill : .center
    }

    private func updateValue() {
        valueLabel.text = "\(hours)"
        let accessibleValue = "\(hours) 小时"
        valueLabel.accessibilityLabel = accessibleValue
        decreaseButton.isEnabled = isRowEnabled && hours > 1
        increaseButton.isEnabled = isRowEnabled && hours < Int.max
        decreaseButton.accessibilityValue = accessibleValue
        increaseButton.accessibilityValue = accessibleValue
        valueLabel.textColor = isRowEnabled ? .label : .tertiaryLabel
        hourUnitLabel.textColor = isRowEnabled ? .label : .tertiaryLabel
        var titleContent = LogRowContent.configuration(
            title: "日志保留",
            symbolName: "clock",
            isEnabled: isRowEnabled
        )
        // The surrounding row already supplies the cell's layout margins.
        titleContent.directionalLayoutMargins = .zero
        titleContentView.configuration = titleContent
    }

    @objc private func prepareHaptics() {
        hapticGenerator.prepare()
    }

    @objc private func decreaseHours() {
        guard isRowEnabled, hours > 1 else { return }
        hours -= 1
        hapticGenerator.impactOccurred()
        updateValue()
        onChange?(hours)
    }

    @objc private func increaseHours() {
        guard isRowEnabled, hours < Int.max else { return }
        hours += 1
        hapticGenerator.impactOccurred()
        updateValue()
        onChange?(hours)
    }
}

private final class RetentionStepperButton: UIButton {
    private static let normalFillColor: UIColor = .tertiarySystemFill
    private static let pressedFillColor = UIColor { traits in
        let alpha: CGFloat = traits.userInterfaceStyle == .dark ? 0.42 : 0.28
        return UIColor(red: 118.0 / 255.0, green: 118.0 / 255.0, blue: 128.0 / 255.0, alpha: alpha)
    }

    private let pillView = UIView()
    private let symbolImageView = UIImageView()

    init(symbolName: String, accessibilityLabel: String) {
        super.init(frame: .zero)
        pillView.backgroundColor = Self.normalFillColor
        pillView.layer.cornerRadius = 6
        pillView.isUserInteractionEnabled = false
        pillView.translatesAutoresizingMaskIntoConstraints = false

        symbolImageView.image = UIImage(
            systemName: symbolName,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        )
        symbolImageView.contentMode = .center
        symbolImageView.tintColor = .systemBlue
        symbolImageView.isUserInteractionEnabled = false
        symbolImageView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(pillView)
        pillView.addSubview(symbolImageView)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 28),
            heightAnchor.constraint(equalToConstant: 44),
            pillView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            pillView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            pillView.leadingAnchor.constraint(equalTo: leadingAnchor),
            pillView.trailingAnchor.constraint(equalTo: trailingAnchor),
            symbolImageView.centerXAnchor.constraint(equalTo: pillView.centerXAnchor),
            symbolImageView.centerYAnchor.constraint(equalTo: pillView.centerYAnchor),
        ])

        self.accessibilityLabel = accessibilityLabel
        self.accessibilityHint = "每次调整 1 小时，超时日志自动删除"
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            guard oldValue != isHighlighted else { return }
            updateAppearance()
        }
    }

    override var isEnabled: Bool {
        didSet {
            guard oldValue != isEnabled else { return }
            updateAppearance()
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.hasDifferentColorAppearance(comparedTo: traitCollection) == true {
            updateAppearance()
        }
    }

    private func updateAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            pillView.backgroundColor = (isHighlighted && isEnabled)
                ? Self.pressedFillColor
                : Self.normalFillColor
            symbolImageView.tintColor = isEnabled ? .systemBlue : .tertiaryLabel
        }
        CATransaction.commit()
    }
}

private final class PlaybackOptionCell: UITableViewCell {
    static let reuseIdentifier = "PlaybackOptionCell"

    private let menuButton = PlaybackOptionMenuButton()

    init() {
        super.init(style: .subtitle, reuseIdentifier: Self.reuseIdentifier)
        selectionStyle = .none
        isAccessibilityElement = false

        menuButton.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(menuButton)
        NSLayoutConstraint.activate([
            menuButton.topAnchor.constraint(equalTo: contentView.topAnchor),
            menuButton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            menuButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            menuButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        title: String,
        symbolName: String,
        value: String,
        accessibilityHint: String,
        menu: UIMenu
    ) {
        menuButton.configure(
            baseConfiguration: defaultContentConfiguration(),
            title: title,
            symbolName: symbolName,
            value: value,
            accessibilityHint: accessibilityHint,
            menu: menu
        )
    }

    func updateValue(_ value: String) {
        menuButton.updateValue(value)
    }
}

private final class PlaybackOptionMenuButton: UIButton {
    private let titleContentView: UIListContentView
    private let valueLabel = UILabel()
    private let rowStack = UIStackView()
    private var rowStackBottomConstraint: NSLayoutConstraint?
    private var baseContentConfiguration = UIListContentConfiguration.subtitleCell()
    private var baseBottomMargin: CGFloat = 0

    init() {
        var initialContent = UIListContentConfiguration.subtitleCell()
        initialContent.directionalLayoutMargins = .zero
        titleContentView = UIListContentView(configuration: initialContent)
        super.init(frame: .zero)
        showsMenuAsPrimaryAction = true
        preservesSuperviewLayoutMargins = true
        directionalLayoutMargins = .zero

        titleContentView.isUserInteractionEnabled = false

        valueLabel.font = .preferredFont(forTextStyle: .body)
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.textColor = .secondaryLabel
        valueLabel.numberOfLines = 0
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)
        valueLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let chevron = UIImageView(image: UIImage(
            systemName: "chevron.up.chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        ))
        chevron.tintColor = .tertiaryLabel
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)

        let valueStack = UIStackView(arrangedSubviews: [valueLabel, chevron])
        valueStack.axis = .horizontal
        valueStack.alignment = .center
        valueStack.spacing = 6
        valueStack.isUserInteractionEnabled = false

        rowStack.addArrangedSubview(titleContentView)
        rowStack.addArrangedSubview(valueStack)
        rowStack.spacing = 12
        rowStack.isUserInteractionEnabled = false
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rowStack)

        let margins = layoutMarginsGuide
        let bottomConstraint = rowStack.bottomAnchor.constraint(equalTo: bottomAnchor)
        rowStackBottomConstraint = bottomConstraint
        NSLayoutConstraint.activate([
            rowStack.topAnchor.constraint(equalTo: topAnchor),
            rowStack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            rowStack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            bottomConstraint,
        ])

        isAccessibilityElement = true
        accessibilityTraits = .button
        updateLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            backgroundColor = isHighlighted ? .tertiarySystemFill : .clear
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            updateLayout()
        }
    }

    func configure(
        baseConfiguration: UIListContentConfiguration,
        title: String,
        symbolName: String,
        value: String,
        accessibilityHint: String,
        menu: UIMenu
    ) {
        var content = baseConfiguration
        content.text = title
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        content.textProperties.numberOfLines = 0
        content.image = UIImage(systemName: symbolName)
        content.imageProperties.tintColor = .systemBlue
        content.imageProperties.reservedLayoutSize = CGSize(width: 30, height: 0)
        content.directionalLayoutMargins.leading = 0
        content.directionalLayoutMargins.trailing = 0
        baseContentConfiguration = content
        baseBottomMargin = content.directionalLayoutMargins.bottom

        valueLabel.text = value
        self.menu = menu
        accessibilityLabel = title
        accessibilityValue = value
        self.accessibilityHint = accessibilityHint
        updateLayout()
    }

    func updateValue(_ value: String) {
        valueLabel.text = value
        accessibilityValue = value
    }

    private func updateLayout() {
        let usesLargeText = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        rowStack.axis = usesLargeText ? .vertical : .horizontal
        rowStack.alignment = usesLargeText ? .fill : .center
        valueLabel.textAlignment = usesLargeText ? .natural : .right

        var content = baseContentConfiguration
        if usesLargeText {
            content.directionalLayoutMargins.bottom = 0
            rowStackBottomConstraint?.constant = -baseBottomMargin
        } else {
            rowStackBottomConstraint?.constant = 0
        }
        titleContentView.configuration = content
    }
}
#endif
