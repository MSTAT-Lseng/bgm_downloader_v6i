#if canImport(UIKit)
import BgmSourceParser
import UIKit

/// Inset-grouped detail screen showing all 12 basic properties, three-stage capability status,
/// official website links, remote update checking, Cookie verification entry, persistent storage cleanup,
/// and module uninstallation for a single installed search source.
public final class SourceDetailViewController: UITableViewController {
    private enum SectionKind: Int, CaseIterable {
        case basicInfo
        case capabilities
        case linksAndUpdate
        case storageAndDanger
    }

    private enum BasicRow {
        case summaryHeader
        case packageName
        case developer
        case version
        case compatibleParser
        case signature
        case enabledToggle
    }

    private enum CapabilityRow {
        case search
        case cookieRequirement
        case performCookieVerification
        case episodes
        case video
    }

    private enum LinkRow {
        case homepage
        case developerWebsite
        case updateEndpoint
        case checkForUpdate
    }

    private enum StorageRow {
        case storageSummary
        case clearStorage
        case uninstall
    }

    private var record: InstalledSourceRecord
    private let store: SourceModuleStore
    private let updateClient: SourceUpdateClient
    private let iconLoader: SourceIconLoader
    private let onDidUpdateRecord: ((InstalledSourceRecord) -> Void)?
    private let onDidUninstall: ((String) -> Void)?

    private var storageSummary = SourceStorageUsageSummary(keyCount: 0, cookieCount: 0)
    private var loadedIcon: UIImage?
    private var isCheckingUpdate = false

    public init(
        record: InstalledSourceRecord,
        store: SourceModuleStore,
        updateClient: SourceUpdateClient = SourceUpdateClient(),
        onDidUpdateRecord: ((InstalledSourceRecord) -> Void)? = nil,
        onDidUninstall: ((String) -> Void)? = nil
    ) {
        self.record = record
        self.store = store
        self.updateClient = updateClient
        self.iconLoader = .shared
        self.onDidUpdateRecord = onDidUpdateRecord
        self.onDidUninstall = onDidUninstall
        super.init(style: .insetGrouped)
        self.title = record.name
        self.hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 56
        loadedIcon = iconLoader.cachedImage(for: record)
        refreshStateAsync()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshStorageUsageAsync()
    }

    // MARK: - Section & Row Layout

    private var basicRows: [BasicRow] {
        [.summaryHeader, .packageName, .developer, .version, .compatibleParser, .signature, .enabledToggle]
    }

    private var capabilityRows: [CapabilityRow] {
        var rows: [CapabilityRow] = [.search, .cookieRequirement]
        if record.capabilities.requiresCookieVerification {
            rows.append(.performCookieVerification)
        }
        rows.append(.episodes)
        rows.append(.video)
        return rows
    }

    private var linkRows: [LinkRow] {
        [.homepage, .developerWebsite, .updateEndpoint, .checkForUpdate]
    }

    private var storageRows: [StorageRow] {
        [.storageSummary, .clearStorage, .uninstall]
    }

    public override func numberOfSections(in tableView: UITableView) -> Int {
        SectionKind.allCases.count
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let kind = SectionKind(rawValue: section) else { return 0 }
        switch kind {
        case .basicInfo: return basicRows.count
        case .capabilities: return capabilityRows.count
        case .linksAndUpdate: return linkRows.count
        case .storageAndDanger: return storageRows.count
        }
    }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard let kind = SectionKind(rawValue: section) else { return nil }
        switch kind {
        case .basicInfo: return "基本信息"
        case .capabilities: return "功能支持"
        case .linksAndUpdate: return "网站与更新"
        case .storageAndDanger: return "存储与维护"
        }
    }

    public override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        guard let kind = SectionKind(rawValue: indexPath.section) else {
            return UITableViewCell()
        }

        switch kind {
        case .basicInfo:
            return configureBasicCell(row: basicRows[indexPath.row])
        case .capabilities:
            return configureCapabilityCell(row: capabilityRows[indexPath.row])
        case .linksAndUpdate:
            return configureLinkCell(row: linkRows[indexPath.row])
        case .storageAndDanger:
            return configureStorageCell(row: storageRows[indexPath.row])
        }
    }

    // MARK: - Cell Builders

    private func configureBasicCell(row: BasicRow) -> UITableViewCell {
        switch row {
        case .summaryHeader:
            let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
            cell.selectionStyle = .none
            var content = cell.defaultContentConfiguration()
            content.text = record.name
            content.textProperties.font = .preferredFont(forTextStyle: .title3)
            content.textProperties.numberOfLines = 1

            let intro = record.description.trimmingCharacters(in: .whitespacesAndNewlines)
            content.secondaryText = intro.isEmpty ? nil : intro
            content.secondaryTextProperties.font = .preferredFont(forTextStyle: .subheadline)
            content.secondaryTextProperties.color = .secondaryLabel
            content.secondaryTextProperties.numberOfLines = 0

            if let loadedIcon {
                content.image = loadedIcon
                content.imageProperties.maximumSize = CGSize(width: 48, height: 48)
                content.imageProperties.cornerRadius = 10
            } else {
                content.image = UIImage(systemName: "shippingbox.fill")
                content.imageProperties.tintColor = .systemBlue
            }
            cell.contentConfiguration = content
            return cell

        case .packageName:
            return makeInlineKeyValueCell(
                title: "包名",
                value: record.packageName,
                selectable: true,
                hint: "点击复制包名"
            )

        case .developer:
            return makeInlineKeyValueCell(title: "开发者", value: record.developer)

        case .version:
            return makeInlineKeyValueCell(
                title: "模块版本",
                value: record.versionName
            )

        case .compatibleParser:
            return makeInlineKeyValueCell(
                title: "兼容解析器版本",
                value: record.compatibleParserVersion,
                valueColor: record.isCompatible() ? .secondaryLabel : .systemRed
            )

        case .signature:
            let cell = makeInlineKeyValueCell(title: "签名信息", value: record.signatureMode.displayName)
            let isSigned = record.signatureMode != .unsigned
            let symbolName = isSigned ? "checkmark.shield" : "xmark"
            let symbol = UIImage(
                systemName: symbolName,
                withConfiguration: UIImage.SymbolConfiguration(textStyle: .body)
            )
            let statusView = UIImageView(image: symbol)
            statusView.tintColor = isSigned ? .systemGreen : .systemRed
            statusView.isAccessibilityElement = false
            cell.accessoryView = statusView
            cell.accessibilityValue = isSigned
                ? "\(record.signatureMode.displayName)，已签名"
                : "\(record.signatureMode.displayName)，未通过签名校验"
            return cell

        case .enabledToggle:
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            cell.selectionStyle = .none
            var content = cell.defaultContentConfiguration()
            content.text = "启用此搜索源"
            cell.contentConfiguration = content

            let toggle = UISwitch()
            toggle.isOn = record.isEnabled
            toggle.addTarget(self, action: #selector(handleEnabledSwitchChanged(_:)), for: .valueChanged)
            cell.accessoryView = toggle
            return cell
        }
    }

    private func configureCapabilityCell(row: CapabilityRow) -> UITableViewCell {
        let caps = record.capabilities
        switch row {
        case .search:
            return makeCapabilityCell(
                title: "原生搜索",
                isSupported: caps.supportsNativeSearch
            )

        case .cookieRequirement:
            return makeCapabilityCell(
                title: "需要 Cookie 验证",
                isSupported: caps.supportsNativeSearch && caps.requiresCookieVerification
            )

        case .performCookieVerification:
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            var content = cell.defaultContentConfiguration()
            content.text = "前往 Cookie 安全验证"
            content.image = UIImage(systemName: "checkmark.shield")
            content.textProperties.color = .systemBlue
            content.imageProperties.tintColor = .systemBlue
            cell.contentConfiguration = content
            cell.accessoryType = .disclosureIndicator
            return cell

        case .episodes:
            return makeCapabilityCell(
                title: "原生选集",
                isSupported: caps.supportsNativeSearch && caps.supportsNativeEpisodes
            )

        case .video:
            return makeCapabilityCell(
                title: "原生视频解析",
                isSupported: caps.supportsNativeSearch && caps.supportsNativeEpisodes && caps.supportsNativeVideo
            )
        }
    }

    private func configureLinkCell(row: LinkRow) -> UITableViewCell {
        switch row {
        case .homepage:
            return makeLinkCell(
                title: "搜索源官方网站",
                symbolName: "safari",
                url: record.homepageURL
            )

        case .developerWebsite:
            return makeLinkCell(
                title: "开发者官方网站",
                symbolName: "person.crop.circle",
                url: record.developerURL
            )

        case .updateEndpoint:
            let hasEndpoint = record.updateURL != nil
            let cell = makeInlineKeyValueCell(
                title: "检测更新 URL",
                value: hasEndpoint ? "已配置" : "未配置"
            )
            let symbol = UIImage(
                systemName: hasEndpoint ? "checkmark" : "xmark",
                withConfiguration: UIImage.SymbolConfiguration(textStyle: .body)
            )
            let statusView = UIImageView(image: symbol)
            statusView.tintColor = hasEndpoint ? .systemGreen : .systemRed
            statusView.isAccessibilityElement = false
            cell.accessoryView = statusView
            cell.accessibilityValue = hasEndpoint ? "已配置" : "未配置"
            return cell

        case .checkForUpdate:
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            var content = cell.defaultContentConfiguration()
            content.text = isCheckingUpdate ? "正在检查更新…" : "检查更新"
            content.image = UIImage(systemName: "arrow.triangle.2.circlepath")

            let canCheck = (record.updateURL != nil) && !isCheckingUpdate
            content.textProperties.color = canCheck ? .systemBlue : .secondaryLabel
            content.imageProperties.tintColor = canCheck ? .systemBlue : .secondaryLabel
            cell.contentConfiguration = content
            cell.selectionStyle = canCheck ? .default : .none

            if isCheckingUpdate {
                let spinner = UIActivityIndicatorView(style: .medium)
                spinner.startAnimating()
                cell.accessoryView = spinner
            }
            return cell
        }
    }

    private func configureStorageCell(row: StorageRow) -> UITableViewCell {
        switch row {
        case .storageSummary:
            return makeKeyValueCell(
                title: "持久化存储占用",
                value: storageSummary.displayText
            )

        case .clearStorage:
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            var content = cell.defaultContentConfiguration()
            content.text = "清空持久化数据与 Cookie"
            content.image = UIImage(systemName: "trash.slash")
            let enabled = !storageSummary.isEmpty
            content.textProperties.color = enabled ? .systemOrange : .secondaryLabel
            content.imageProperties.tintColor = enabled ? .systemOrange : .secondaryLabel
            cell.contentConfiguration = content
            cell.selectionStyle = enabled ? .default : .none
            return cell

        case .uninstall:
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            var content = cell.defaultContentConfiguration()
            content.text = "卸载此搜索源"
            content.image = UIImage(systemName: "trash")
            content.textProperties.color = .systemRed
            content.imageProperties.tintColor = .systemRed
            cell.contentConfiguration = content
            return cell
        }
    }

    private func makeCapabilityCell(title: String, isSupported: Bool) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.selectionStyle = .none
        var content = cell.defaultContentConfiguration()
        content.text = title
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        content.textProperties.numberOfLines = 1
        cell.contentConfiguration = content

        let symbol = UIImage(systemName: isSupported ? "checkmark" : "xmark",
                             withConfiguration: UIImage.SymbolConfiguration(textStyle: .body))
        let statusView = UIImageView(image: symbol)
        statusView.tintColor = isSupported ? .systemGreen : .secondaryLabel
        statusView.isAccessibilityElement = false
        cell.accessoryView = statusView
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = title
        cell.accessibilityValue = isSupported ? "是" : "否"
        return cell
    }

    private func makeInlineKeyValueCell(
        title: String,
        value: String,
        valueColor: UIColor = .secondaryLabel,
        selectable: Bool = false,
        hint: String? = nil
    ) -> UITableViewCell {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        cell.selectionStyle = selectable ? .default : .none
        var content = UIListContentConfiguration.valueCell()
        content.prefersSideBySideTextAndSecondaryText = true
        content.text = title
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        content.textProperties.numberOfLines = 1
        content.secondaryText = value
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .body)
        content.secondaryTextProperties.color = valueColor
        content.secondaryTextProperties.numberOfLines = 1
        content.secondaryTextProperties.lineBreakMode = .byTruncatingMiddle
        cell.contentConfiguration = content
        cell.accessibilityLabel = title
        cell.accessibilityValue = value
        cell.accessibilityHint = hint
        return cell
    }

    private func makeKeyValueCell(
        title: String,
        value: String,
        valueColor: UIColor = .secondaryLabel,
        selectable: Bool = false,
        hint: String? = nil
    ) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.selectionStyle = selectable ? .default : .none
        var content = cell.defaultContentConfiguration()
        content.text = title
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        content.secondaryText = value
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .subheadline)
        content.secondaryTextProperties.color = valueColor
        content.secondaryTextProperties.numberOfLines = 0
        cell.contentConfiguration = content
        cell.accessibilityHint = hint
        return cell
    }

    private func makeLinkCell(title: String, symbolName: String, url: URL?) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        var content = cell.defaultContentConfiguration()
        content.text = title
        content.image = UIImage(systemName: symbolName)
        if let url {
            content.secondaryText = url.absoluteString
            content.secondaryTextProperties.color = .secondaryLabel
            content.imageProperties.tintColor = .systemBlue
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
        } else {
            content.secondaryText = "未提供"
            content.textProperties.color = .secondaryLabel
            content.secondaryTextProperties.color = .tertiaryLabel
            content.imageProperties.tintColor = .secondaryLabel
            cell.accessoryType = .none
            cell.selectionStyle = .none
        }
        content.secondaryTextProperties.numberOfLines = 1
        cell.contentConfiguration = content
        return cell
    }

    // MARK: - Selection & Actions

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let kind = SectionKind(rawValue: indexPath.section) else { return }

        switch kind {
        case .basicInfo:
            if basicRows[indexPath.row] == .packageName {
                UIPasteboard.general.string = record.packageName
                presentNotice(title: "已复制包名", message: record.packageName)
            }

        case .capabilities:
            if capabilityRows[indexPath.row] == .performCookieVerification {
                presentCookieVerificationSheet()
            }

        case .linksAndUpdate:
            switch linkRows[indexPath.row] {
            case .homepage:
                if let url = record.homepageURL { openExternalURL(url) }
            case .developerWebsite:
                if let url = record.developerURL { openExternalURL(url) }
            case .updateEndpoint:
                break
            case .checkForUpdate:
                if record.updateURL != nil && !isCheckingUpdate {
                    performUpdateCheck()
                }
            }

        case .storageAndDanger:
            switch storageRows[indexPath.row] {
            case .storageSummary:
                break
            case .clearStorage:
                if !storageSummary.isEmpty {
                    confirmClearStorage(from: indexPath)
                }
            case .uninstall:
                confirmUninstall(from: indexPath)
            }
        }
    }

    @objc private func handleEnabledSwitchChanged(_ sender: UISwitch) {
        let targetState = sender.isOn
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let updated = try await self.store.setEnabled(targetState, forPackageName: self.record.packageName)
                self.record = updated
                self.onDidUpdateRecord?(updated)
            } catch {
                sender.setOn(!targetState, animated: true)
                self.presentNotice(title: "更新状态失败", message: error.localizedDescription)
            }
        }
    }

    private func presentCookieVerificationSheet() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let session = try await self.store.makeSession(forPackageName: self.record.packageName)
                let challenge = try session.makeCookieChallenge()
                let verifierVC = SourceCookieVerificationViewController(
                    session: session,
                    challenge: challenge
                ) { [weak self] succeeded in
                    guard let self else { return }
                    self.refreshStorageUsageAsync()
                    if succeeded {
                        self.presentNotice(title: "验证已完成", message: "Cookie 已保存至该搜索源的持久化存储。")
                    }
                }
                let nav = UINavigationController(rootViewController: verifierVC)
                nav.modalPresentationStyle = .pageSheet
                self.present(nav, animated: true)
            } catch {
                BgmSourceModule.logger.e("Failed to start cookie verification for '\(self.record.packageName)'", error: error)
                self.presentNotice(title: "无法启动 Cookie 验证", message: error.localizedDescription)
            }
        }
    }

    private func performUpdateCheck() {
        isCheckingUpdate = true
        tableView.reloadSections(IndexSet(integer: SectionKind.linksAndUpdate.rawValue), with: .none)

        let currentRecord = record
        let client = updateClient
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isCheckingUpdate = false
                self.tableView.reloadSections(IndexSet(integer: SectionKind.linksAndUpdate.rawValue), with: .none)
            }

            do {
                let result = try await client.checkForUpdate(for: currentRecord)
                switch result {
                case .upToDate(_, let remoteVersionName, _):
                    self.presentNotice(
                        title: "已是最新版本",
                        message: "当前版本 v\(currentRecord.versionName)（远程版本 v\(remoteVersionName)）无需更新。"
                    )

                case .incompatibleParserVersion(_, let remoteManifest, let currentParserVersion):
                    self.presentNotice(
                        title: "发现新版本但解析器不兼容",
                        message: "远程新版本 v\(remoteManifest.versionName) 要求解析器版本范围 \(remoteManifest.compatibleParserVersion ?? "")，当前应用内置引擎版本为 v\(currentParserVersion)，请先更新应用。"
                    )

                case .updateAvailable(_, let remoteManifest):
                    self.promptApplyUpdate(remoteManifest: remoteManifest)
                }
            } catch {
                BgmSourceModule.logger.e("Update check failed in detail view for '\(currentRecord.packageName)'", error: error)
                self.presentNotice(title: "检查更新失败", message: error.localizedDescription)
            }
        }
    }

    private func promptApplyUpdate(remoteManifest: SourceRemoteUpdateManifest) {
        var message = "发现新版本 v\(remoteManifest.versionName)（版本代码 \(remoteManifest.versionCode)）。"
        if let changelog = remoteManifest.changelog, !changelog.isEmpty {
            message += "\n\n更新说明：\n\(changelog)"
        }

        let alert = UIAlertController(title: "发现可用更新", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "稍后", style: .cancel))
        alert.addAction(UIAlertAction(title: "立即更新", style: .default) { [weak self] _ in
            self?.applyRemoteUpdate(remoteManifest)
        })
        present(alert, animated: true)
    }

    private func applyRemoteUpdate(_ remoteManifest: SourceRemoteUpdateManifest) {
        isCheckingUpdate = true
        tableView.reloadSections(IndexSet(integer: SectionKind.linksAndUpdate.rawValue), with: .none)

        let pkgName = record.packageName
        let client = updateClient
        let moduleStore = store
        let loader = iconLoader

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isCheckingUpdate = false
                self.tableView.reloadData()
            }

            do {
                let outcome = try await client.performUpdate(
                    for: pkgName,
                    using: remoteManifest,
                    in: moduleStore
                )
                loader.invalidate(packageName: pkgName)
                self.record = outcome.record
                self.title = outcome.record.name
                self.loadedIcon = await loader.loadIcon(for: outcome.record, from: moduleStore)
                self.onDidUpdateRecord?(outcome.record)
                self.presentNotice(
                    title: "更新成功",
                    message: "搜索源“\(outcome.record.name)”已更新至 v\(outcome.record.versionName)。"
                )
            } catch {
                BgmSourceModule.logger.e("Remote update failed in detail view for '\(pkgName)'", error: error)
                self.presentNotice(title: "更新失败", message: error.localizedDescription)
            }
        }
    }

    private func confirmClearStorage(from indexPath: IndexPath) {
        let alert = UIAlertController(
            title: "清空持久化数据",
            message: "确定要清空“\(record.name)”保存的所有键值数据与 Cookie 吗？此操作不可撤销。",
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "清空数据", style: .destructive) { [weak self] _ in
            self?.performClearStorage()
        })
        if let popover = alert.popoverPresentationController {
            popover.sourceView = tableView
            popover.sourceRect = tableView.rectForRow(at: indexPath)
        }
        present(alert, animated: true)
    }

    private func performClearStorage() {
        let pkgName = record.packageName
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.store.clearPersistentData(forPackageName: pkgName)
                self.storageSummary = SourceStorageUsageSummary(keyCount: 0, cookieCount: 0)
                self.tableView.reloadSections(IndexSet(integer: SectionKind.storageAndDanger.rawValue), with: .automatic)
                self.presentNotice(title: "已清空", message: "该搜索源的持久化存储与 Cookie 已清空。")
            } catch {
                self.presentNotice(title: "清空失败", message: error.localizedDescription)
            }
        }
    }

    private func confirmUninstall(from indexPath: IndexPath) {
        let alert = UIAlertController(
            title: "卸载搜索源",
            message: "确定要卸载“\(record.name)”吗？卸载后将一并删除该模块压缩包及其保存的所有持久化数据与 Cookie。",
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "卸载", style: .destructive) { [weak self] _ in
            self?.performUninstall()
        })
        if let popover = alert.popoverPresentationController {
            popover.sourceView = tableView
            popover.sourceRect = tableView.rectForRow(at: indexPath)
        }
        present(alert, animated: true)
    }

    private func performUninstall() {
        let pkgName = record.packageName
        let loader = iconLoader
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await self.store.uninstall(packageName: pkgName)
                loader.invalidate(packageName: pkgName)
                self.onDidUninstall?(pkgName)
                self.navigationController?.popViewController(animated: true)
            } catch {
                self.presentNotice(title: "卸载失败", message: error.localizedDescription)
            }
        }
    }

    // MARK: - Helpers

    private func refreshStateAsync() {
        let currentRecord = record
        let moduleStore = store
        let loader = iconLoader
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let latest = try? await moduleStore.source(forPackageName: currentRecord.packageName) {
                self.record = latest
                self.title = latest.name
            }
            if self.loadedIcon == nil {
                self.loadedIcon = await loader.loadIcon(for: self.record, from: moduleStore)
            }
            if let usage = try? await moduleStore.storageUsage(forPackageName: self.record.packageName) {
                self.storageSummary = usage
            }
            self.tableView.reloadData()
        }
    }

    private func refreshStorageUsageAsync() {
        let pkgName = record.packageName
        let moduleStore = store
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let usage = try? await moduleStore.storageUsage(forPackageName: pkgName) {
                self.storageSummary = usage
                self.tableView.reloadSections(IndexSet(integer: SectionKind.storageAndDanger.rawValue), with: .none)
            }
        }
    }

    private func openExternalURL(_ url: URL) {
        BgmSourceModule.logger.v("Opening external source URL: \(url.absoluteString)")
        UIApplication.shared.open(url, options: [:]) { [weak self] success in
            guard !success, let self else { return }
            BgmSourceModule.logger.e("Failed to open external source URL: \(url.absoluteString)")
            self.presentNotice(title: "无法打开链接", message: url.absoluteString)
        }
    }

    private func presentNotice(title: String, message: String) {
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }
}
#endif
