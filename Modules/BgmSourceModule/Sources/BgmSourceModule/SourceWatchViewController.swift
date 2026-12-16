#if canImport(UIKit) && canImport(WebKit)
import BgmSourceParser
import UIKit

/// Watch sheet with source icons, inline search results, and a keyboard-aware bottom search field.
public final class SourceWatchViewController: UIViewController, UITableViewDataSource, UITableViewDelegate,
    UISearchBarDelegate, UIAdaptivePresentationControllerDelegate {
    private enum Operation {
        case sources
        case search(String)
        case episodes(URL)
        case video(SourceEpisode)
    }

    private enum Row {
        case source(InstalledSourceRecord)
        case result(String, SourceSearchItem)
        case message(String, String)
        case episode(SourceEpisode)
    }

    private struct Section {
        let title: String?
        let rows: [Row]
    }

    private let store: SourceModuleStore
    private var keyword: String
    private var session: SourceParserSession?
    private var sources: [InstalledSourceRecord] = []
    private var sessions: [String: SourceParserSession] = [:]
    private var results: [String: [SourceSearchItem]] = [:]
    private var resultKeywords: [String: String] = [:]
    private var sourceMessages: [String: String] = [:]
    private var expandedSources: Set<String> = []
    private var selectedPackageName: String?
    private var icons: [String: UIImage] = [:]
    private var iconTasks: [String: Task<Void, Never>] = [:]
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private var browserToFlush: SourceBrowserViewController?
    private let initialOperation: Operation
    private var sections: [Section] = []
    private var task: Task<Void, Never>?
    private var operationID = UUID()
    private var isBusy = false
    private var retryOperation: Operation?
    private let searchBar = UISearchBar()
    private let statusLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)

    /// Uses only enabled sources, in the order configured in source management.
    public init(keyword: String, store: SourceModuleStore = SourceModuleStore()) {
        self.keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        self.store = store
        self.initialOperation = .sources
        super.init(nibName: nil, bundle: nil)
        title = "选择搜索源"
        hidesBottomBarWhenPushed = true
    }

    private init(
        keyword: String,
        store: SourceModuleStore,
        session: SourceParserSession? = nil,
        operation: Operation,
        title: String
    ) {
        self.keyword = keyword
        self.store = store
        self.session = session
        self.initialOperation = operation
        super.init(nibName: nil, bundle: nil)
        self.title = title
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        task?.cancel()
        iconTasks.values.forEach { $0.cancel() }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        tableView.dataSource = self
        tableView.delegate = self
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 64
        tableView.keyboardDismissMode = .onDrag
        switch initialOperation {
        case .sources:
            searchBar.placeholder = "输入番剧名称"
            searchBar.text = keyword
            searchBar.delegate = self
            searchBar.searchBarStyle = .minimal
            searchBar.autocapitalizationType = .none
            searchBar.searchTextField.adjustsFontForContentSizeCategory = true
            searchBar.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(searchBar)
            NSLayoutConstraint.activate([
                searchBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
                searchBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
                searchBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
                searchBar.heightAnchor.constraint(greaterThanOrEqualToConstant: 56),
                tableView.bottomAnchor.constraint(equalTo: searchBar.topAnchor),
            ])
            navigationItem.leftBarButtonItem = UIBarButtonItem(
                barButtonSystemItem: .close, target: self, action: #selector(close)
            )
            navigationController?.presentationController?.delegate = self
        case .search, .episodes, .video:
            tableView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor).isActive = true
        }

        statusLabel.font = .preferredFont(forTextStyle: .body)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textColor = .secondaryLabel
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        retryButton.setTitle("重试", for: .normal)
        retryButton.addTarget(self, action: #selector(retry), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [spinner, statusLabel, retryButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        let background = UIView()
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: background.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: background.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: background.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: background.trailingAnchor, constant: -24),
        ])
        tableView.backgroundView = background
        run(initialOperation)
    }

    @objc private func close() {
        cancelPendingWork()
        dismiss(animated: true)
    }

    public func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        cancelPendingWork()
    }

    private func cancelPendingWork() {
        task?.cancel()
        operationID = UUID()
        iconTasks.values.forEach { $0.cancel() }
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if navigationController?.viewControllers.contains(where: { $0 === self }) != true
            || navigationController?.isBeingDismissed == true {
            cancelPendingWork()
        }
    }

    public func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    public func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].title
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "WatchRow")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "WatchRow")
        var content = cell.defaultContentConfiguration()
        cell.accessoryView = nil
        cell.accessoryType = .disclosureIndicator
        cell.selectionStyle = .default
        cell.accessibilityValue = nil
        cell.accessibilityHint = nil
        switch sections[indexPath.section].rows[indexPath.row] {
        case .source(let record):
            content.text = record.name
            content.directionalLayoutMargins.leading = 16
            content.imageToTextPadding = 12
            content.image = icons[record.packageName] ?? SourceIconLoader.shared.cachedImage(for: record)
                ?? UIImage(systemName: "globe")
            content.imageProperties.maximumSize = CGSize(width: 32, height: 32)
            content.imageProperties.reservedLayoutSize = CGSize(width: 32, height: 32)
            content.imageProperties.cornerRadius = 6
            cell.accessoryType = .none
            cell.accessoryView = UIImageView(image: UIImage(systemName:
                expandedSources.contains(record.packageName) ? "chevron.down" : "chevron.right"
            ))
            cell.accessoryView?.tintColor = .tertiaryLabel
            cell.accessibilityValue = expandedSources.contains(record.packageName) ? "已展开" : "已收起"
            cell.accessibilityHint = "展开或收起搜索结果"
        case .result(_, let item):
            content.text = item.title
            content.directionalLayoutMargins.leading = 76
        case .message(_, let message):
            content.text = message
            content.textProperties.color = .secondaryLabel
            content.directionalLayoutMargins.leading = 76
            cell.accessoryType = .none
        case .episode(let episode):
            content.text = episode.title
        }
        content.textProperties.numberOfLines = 0
        content.secondaryTextProperties.numberOfLines = 0
        cell.contentConfiguration = content
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !isBusy else { return }
        switch sections[indexPath.section].rows[indexPath.row] {
        case .source(let record):
            guard updateKeyword() else { return }
            selectedPackageName = record.packageName
            if expandedSources.contains(record.packageName), resultKeywords[record.packageName] == keyword {
                expandedSources.remove(record.packageName)
                rebuildSourceSections()
            } else if results[record.packageName] != nil, resultKeywords[record.packageName] == keyword {
                expandedSources.insert(record.packageName)
                rebuildSourceSections()
            } else {
                run(.search(record.packageName))
            }
        case .message(let packageName, _):
            guard updateKeyword() else { return }
            run(.search(packageName))
        case .result(let packageName, let item):
            guard let resultSession = sessions[packageName] else { return }
            let controller = SourceWatchViewController(
                keyword: keyword,
                store: store,
                session: resultSession,
                operation: .episodes(item.detailURL),
                title: item.title
            )
            navigationController?.pushViewController(controller, animated: true)
        case .episode(let episode):
            run(.video(episode))
        }
    }

    public func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        guard !isBusy, updateKeyword() else { return }
        if let packageName = selectedPackageName {
            run(.search(packageName))
        }
    }

    public func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        // Hide results as soon as the query changes so a result always belongs to the visible keyword.
        results.removeAll()
        resultKeywords.removeAll()
        sourceMessages.removeAll()
        expandedSources.removeAll()
        rebuildSourceSections()
    }

    private func rebuildSourceSections() {
        sections = sources.map { record in
            let packageName = record.packageName
            var rows: [Row] = [.source(record)]
            if expandedSources.contains(packageName) {
                rows += (results[packageName] ?? []).map { .result(packageName, $0) }
                if let message = sourceMessages[packageName] {
                    rows.append(.message(packageName, message))
                }
            }
            return Section(title: nil, rows: rows)
        }
        tableView.reloadData()
        updateBackground()
    }

    private func loadSourceIcons() {
        for record in sources where iconTasks[record.packageName] == nil {
            let store = self.store
            iconTasks[record.packageName] = Task { @MainActor [weak self] in
                let image = await SourceIconLoader.shared.loadIcon(for: record, from: store)
                guard !Task.isCancelled, let self, let image else { return }
                self.icons[record.packageName] = image
                if let section = self.sources.firstIndex(where: { $0.packageName == record.packageName }),
                   let cell = self.tableView.cellForRow(at: IndexPath(row: 0, section: section)),
                   var content = cell.contentConfiguration as? UIListContentConfiguration {
                    content.image = image
                    cell.contentConfiguration = content
                }
            }
        }
    }

    private func showSourceMessage(_ message: String, for operation: Operation) {
        guard case .search(let packageName) = operation else { return }
        sourceMessages[packageName] = message
        rebuildSourceSections()
    }

    private func updateKeyword() -> Bool {
        keyword = (searchBar.text ?? keyword).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else {
            searchBar.becomeFirstResponder()
            return false
        }
        searchBar.resignFirstResponder()
        return true
    }

    @objc private func retry() {
        if let retryOperation { run(retryOperation) }
    }

    private func run(_ operation: Operation, allowsVerification: Bool = true) {
        task?.cancel()
        let id = UUID()
        operationID = id
        retryOperation = operation
        if case .search(let packageName) = operation {
            selectedPackageName = packageName
            expandedSources.insert(packageName)
            results[packageName] = nil
            resultKeywords[packageName] = keyword
            showSourceMessage("正在搜索…", for: operation)
        }
        isBusy = true
        tableView.allowsSelection = false
        searchBar.isUserInteractionEnabled = false
        statusLabel.text = "正在加载…"
        retryButton.isHidden = true
        spinner.startAnimating()
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: UIActivityIndicatorView(style: .medium))
        (navigationItem.rightBarButtonItem?.customView as? UIActivityIndicatorView)?.startAnimating()
        updateBackground()

        task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.operationID == id {
                    self.isBusy = false
                    self.tableView.allowsSelection = true
                    self.searchBar.isUserInteractionEnabled = true
                    self.spinner.stopAnimating()
                    self.navigationItem.rightBarButtonItem = nil
                    self.updateBackground()
                }
            }
            do {
                if let browser = self.browserToFlush {
                    await browser.flushCookies()
                    try Task.checkCancellation()
                    self.browserToFlush = nil
                }
                switch operation {
                case .sources:
                    let records = try await self.store.listSources(onlyEnabled: true)
                    try Task.checkCancellation()
                    self.sources = records
                    self.rebuildSourceSections()
                    self.loadSourceIcons()
                    self.statusLabel.text = "暂无已启用的搜索源\n请在“源”标签页导入并启用搜索源，然后重新加载。"
                    self.retryButton.setTitle("重新加载", for: .normal)
                    self.retryButton.isHidden = !records.isEmpty
                case .search(let packageName):
                    guard let record = try await self.store.source(forPackageName: packageName), record.isEnabled else {
                        throw SourceModuleError.sourceNotFound(packageName)
                    }
                    try Task.checkCancellation()
                    if self.sessions[packageName]?.package.manifest.versionCode != record.versionCode {
                        self.sessions[packageName] = try await self.store.makeSession(forPackageName: packageName)
                    }
                    try Task.checkCancellation()
                    guard let session = self.sessions[packageName] else { return }
                    let outcome = try await session.search(keyword: self.keyword)
                    try Task.checkCancellation()
                    switch outcome {
                    case .results(let items):
                        self.results[packageName] = items
                        self.sourceMessages[packageName] = items.isEmpty ? "未找到相关番剧，点击重试或修改下方名称。" : nil
                        self.rebuildSourceSections()
                    case .openInBrowser(let action):
                        self.showSourceMessage("点击重新搜索", for: operation)
                        self.showBrowser(action, session: session, title: record.name)
                    case .requiresCookieVerification(let challenge):
                        self.verify(challenge, session: session, retrying: operation, allowed: allowsVerification)
                    }
                case .episodes(let url):
                    guard let session = self.session else { return }
                    let outcome = try await session.fetchEpisodes(detailURL: url)
                    try Task.checkCancellation()
                    switch outcome {
                    case .catalog(let catalog):
                        self.sections = catalog.lines.flatMap { line in
                            line.groups.compactMap { group -> Section? in
                                guard !group.episodes.isEmpty else { return nil }
                                let heading = [line.name, group.name].compactMap { $0 }.filter { !$0.isEmpty }
                                return Section(
                                    title: heading.isEmpty ? "选集" : heading.joined(separator: " · "),
                                    rows: group.episodes.map(Row.episode)
                                )
                            }
                        }
                        self.statusLabel.text = "该搜索源未返回剧集\n请返回选择其他结果或搜索源。"
                    case .openInBrowser(let action):
                        self.showBrowser(action, session: session, title: self.title ?? "选集")
                    case .requiresCookieVerification(let challenge):
                        self.verify(challenge, session: session, retrying: operation, allowed: allowsVerification)
                    }
                case .video(let episode):
                    guard let session = self.session else { return }
                    let outcome = try await session.resolveVideo(playPageURL: episode.playPageURL)
                    try Task.checkCancellation()
                    switch outcome {
                    case .stream(let stream):
                        var headers = stream.headers
                        if !headers.keys.contains(where: { $0.caseInsensitiveCompare("User-Agent") == .orderedSame }) {
                            headers["User-Agent"] = session.package.manifest.features.video?.userAgent
                                ?? session.package.manifest.userAgent ?? BgmSourceParser.defaultUserAgent
                        }
                        self.showBrowser(
                            SourceBrowserNavigationAction(url: stream.url, headers: headers),
                            session: session,
                            title: episode.title
                        )
                    case .openInBrowser(let action):
                        self.showBrowser(action, session: session, title: episode.title)
                    case .requiresCookieVerification(let challenge):
                        self.verify(challenge, session: session, retrying: operation, allowed: allowsVerification)
                    }
                }
                self.tableView.reloadData()
            } catch {
                guard !Task.isCancelled, self.operationID == id else { return }
                BgmSourceModule.logger.e("Watch operation failed", error: error)
                self.statusLabel.text = error.localizedDescription
                self.retryButton.setTitle("重试", for: .normal)
                self.retryButton.isHidden = false
                if case .search = operation {
                    self.showSourceMessage("\(error.localizedDescription)\n点击重试", for: operation)
                } else if !self.sections.isEmpty, self.navigationController?.topViewController === self {
                    let alert = UIAlertController(title: "加载失败", message: error.localizedDescription, preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "取消", style: .cancel))
                    alert.addAction(UIAlertAction(title: "重试", style: .default) { [weak self] _ in
                        self?.run(operation)
                    })
                    self.present(alert, animated: true)
                }
            }
        }
    }

    private func updateBackground() {
        tableView.backgroundView?.isHidden = !sections.isEmpty
    }

    private func showBrowser(_ action: SourceBrowserNavigationAction, session: SourceParserSession, title: String) {
        guard let scheme = action.url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            BgmSourceModule.logger.w("Blocked unsupported URL scheme in watch browser: \(action.url.absoluteString)")
            statusLabel.text = "该搜索源返回了不支持的链接，请返回选择其他搜索源。"
            retryButton.isHidden = false
            if !sections.isEmpty {
                let alert = UIAlertController(title: "无法打开链接", message: statusLabel.text, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "好", style: .default))
                present(alert, animated: true)
            }
            return
        }
        guard navigationController?.topViewController === self else { return }
        let browser = SourceBrowserViewController(action: action, session: session)
        browser.title = title
        browserToFlush = browser
        navigationController?.pushViewController(browser, animated: true)
        // Returning from the browser exposes a useful action instead of an empty loading page.
        statusLabel.text = "可重新加载，或返回选择其他搜索源。"
        retryButton.setTitle("重新加载", for: .normal)
        retryButton.isHidden = false
    }

    private func verify(
        _ challenge: SourceCookieChallenge,
        session: SourceParserSession,
        retrying operation: Operation,
        allowed: Bool
    ) {
        guard navigationController?.topViewController === self else { return }
        statusLabel.text = allowed ? "需要完成安全验证后才能继续。" : "搜索源仍要求安全验证，请重试验证或选择其他搜索源。"
        retryButton.setTitle("继续验证", for: .normal)
        retryButton.isHidden = false
        showSourceMessage("\(statusLabel.text ?? "需要安全验证")\n点击继续验证", for: operation)
        // A source can report valid cookies and immediately challenge again. Require a manual retry then.
        guard allowed else {
            BgmSourceModule.logger.w("Source '\(challenge.packageName)' requested cookie verification again immediately after verification")
            if !sections.isEmpty, case .episodes = initialOperation {
                let alert = UIAlertController(title: "仍需安全验证", message: statusLabel.text, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "取消", style: .cancel))
                alert.addAction(UIAlertAction(title: "继续验证", style: .default) { [weak self] _ in
                    self?.run(operation)
                })
                present(alert, animated: true)
            }
            return
        }
        let verificationID = operationID
        let controller = SourceCookieVerificationViewController(
            session: session,
            challenge: challenge,
            autoVerifyOnNavigationFinish: false
        ) { [weak self] succeeded in
            guard let self, succeeded, self.operationID == verificationID,
                  self.navigationController?.topViewController === self else { return }
            self.run(operation, allowsVerification: false)
        }
        let navigation = UINavigationController(rootViewController: controller)
        navigation.modalPresentationStyle = .fullScreen
        navigation.isModalInPresentation = true
        present(navigation, animated: true)
    }
}
#endif
