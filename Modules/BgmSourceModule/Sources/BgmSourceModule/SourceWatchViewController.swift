#if canImport(UIKit) && canImport(WebKit)
import BgmSourceParser
import UIKit

/// Source selection, search results, and episode selection for a subject's watch action.
public final class SourceWatchViewController: UITableViewController, UISearchBarDelegate {
    private enum Operation {
        case sources
        case search(String)
        case episodes(URL)
        case video(SourceEpisode)
    }

    private enum Row {
        case source(InstalledSourceRecord)
        case result(SourceSearchItem)
        case episode(SourceEpisode)
    }

    private struct Section {
        let title: String?
        let rows: [Row]
    }

    private let store: SourceModuleStore
    private var keyword: String
    private var session: SourceParserSession?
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
        super.init(style: .insetGrouped)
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
        super.init(style: .insetGrouped)
        self.title = title
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        task?.cancel()
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 64
        tableView.keyboardDismissMode = .onDrag
        switch initialOperation {
        case .sources, .search:
            searchBar.placeholder = "输入番剧名称"
            searchBar.text = keyword
            searchBar.delegate = self
            searchBar.searchBarStyle = .minimal
            searchBar.autocapitalizationType = .none
            searchBar.sizeToFit()
            tableView.tableHeaderView = searchBar
        case .episodes, .video:
            break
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

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if case .sources = initialOperation, !isBusy, !sections.isEmpty {
            run(.sources)
        }
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if navigationController?.viewControllers.contains(where: { $0 === self }) != true
            || navigationController?.isBeingDismissed == true {
            task?.cancel()
            operationID = UUID()
        }
    }

    public override func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].title
    }

    public override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard case .sources = initialOperation else { return nil }
        return "按优先级显示已启用的搜索源。可修改上方番剧名称，再选择搜索源。"
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "WatchRow")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "WatchRow")
        var content = cell.defaultContentConfiguration()
        switch sections[indexPath.section].rows[indexPath.row] {
        case .source(let record):
            content.text = record.name
            content.secondaryText = record.capabilities.badgeTitles.joined(separator: " · ")
        case .result(let item):
            content.text = item.title
            content.secondaryText = item.detailURL.host
        case .episode(let episode):
            content.text = episode.title
        }
        content.textProperties.numberOfLines = 0
        content.secondaryTextProperties.numberOfLines = 0
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !isBusy else { return }
        switch sections[indexPath.section].rows[indexPath.row] {
        case .source(let record):
            guard updateKeyword() else { return }
            let controller = SourceWatchViewController(
                keyword: keyword,
                store: store,
                operation: .search(record.packageName),
                title: record.name
            )
            navigationController?.pushViewController(controller, animated: true)
        case .result(let item):
            let controller = SourceWatchViewController(
                keyword: keyword,
                store: store,
                session: session,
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
        if case .search(let packageName) = initialOperation {
            run(.search(packageName))
        }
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
        if case .search = operation {
            sections = []
            tableView.reloadData()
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
                    self.sections = records.isEmpty ? [] : [Section(title: nil, rows: records.map(Row.source))]
                    self.statusLabel.text = "暂无已启用的搜索源\n请在“源”标签页导入并启用搜索源，然后重新加载。"
                    self.retryButton.setTitle("重新加载", for: .normal)
                    self.retryButton.isHidden = !records.isEmpty
                case .search(let packageName):
                    guard let record = try await self.store.source(forPackageName: packageName), record.isEnabled else {
                        throw SourceModuleError.sourceNotFound(packageName)
                    }
                    try Task.checkCancellation()
                    if self.session?.package.manifest.versionCode != record.versionCode {
                        self.session = try await self.store.makeSession(forPackageName: packageName)
                    }
                    try Task.checkCancellation()
                    guard let session = self.session else { return }
                    let outcome = try await session.search(keyword: self.keyword)
                    try Task.checkCancellation()
                    switch outcome {
                    case .results(let items):
                        self.sections = items.isEmpty ? [] : [Section(title: "搜索结果", rows: items.map(Row.result))]
                        self.statusLabel.text = "未找到相关番剧\n请修改上方名称后重新搜索，或返回选择其他源。"
                    case .openInBrowser(let action):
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
                self.statusLabel.text = error.localizedDescription
                self.retryButton.setTitle("重试", for: .normal)
                self.retryButton.isHidden = false
                if !self.sections.isEmpty, self.navigationController?.topViewController === self {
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
        // A source can report valid cookies and immediately challenge again. Require a manual retry then.
        guard allowed else {
            if !sections.isEmpty {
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
        navigation.isModalInPresentation = true
        present(navigation, animated: true)
    }
}
#endif
