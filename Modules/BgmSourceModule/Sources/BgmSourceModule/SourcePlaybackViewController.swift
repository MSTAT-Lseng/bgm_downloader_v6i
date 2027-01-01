#if canImport(UIKit) && canImport(WebKit)
import BgmCore
import BgmSourceParser
import UIKit

/// Snapshot of loaded lines, active line, and current episode passed when requesting a download.
public struct SourcePlaybackDownloadContext {
    public struct LineGroup {
        public let title: String
        public let episodes: [SourceEpisode]

        public init(title: String, episodes: [SourceEpisode]) {
            self.title = title
            self.episodes = episodes
        }
    }

    public let session: SourceParserSession
    public let item: SourceSearchItem
    public let lines: [LineGroup]
    public let currentLineIndex: Int
    public let activeEpisode: IndexPath?

    public init(
        session: SourceParserSession,
        item: SourceSearchItem,
        lines: [LineGroup],
        currentLineIndex: Int,
        activeEpisode: IndexPath?
    ) {
        self.session = session
        self.item = item
        self.lines = lines
        self.currentLineIndex = currentLineIndex
        self.activeEpisode = activeEpisode
    }
}

/// A persistent native player above a scrolling line menu and episode list.
public final class SourcePlaybackViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private enum Operation {
        case catalog
        case episode(IndexPath)
    }

    private struct EpisodeSection {
        let title: String
        let episodes: [SourceEpisode]
    }

    private static let selectEpisodeImage: UIImage? = loadBundledImage(named: "player_select_episode")
    private static let loadFailedImage: UIImage? = loadBundledImage(named: "player_load_failed")
    private static let bottomCanvasColor = UIColor(red: 0.086, green: 0.086, blue: 0.095, alpha: 1.0)
    private static let episodeCardColor = UIColor(white: 1.0, alpha: 0.065)
    private static let episodeCardHighlightedColor = UIColor(white: 1.0, alpha: 0.13)
    private static let listSeparatorColor = UIColor.white.withAlphaComponent(0.08)

    private let session: SourceParserSession
    private let item: SourceSearchItem
    private let onRequestDownload: ((UIViewController, SourcePlaybackDownloadContext) -> Void)?
    private lazy var downloadBarButton: UIBarButtonItem = {
        let button = UIBarButtonItem(
            image: UIImage(systemName: "arrow.down.circle"),
            style: .plain,
            target: self,
            action: #selector(handleDownloadTapped)
        )
        button.accessibilityLabel = "缓存下载"
        button.isEnabled = false
        return button
    }()
    private let topBarView = PlaybackNavigationBarView()
    private let playerView = SourceNativePlayerView()
    private let bottomContainerView = UIView()
    private let ambientLightView = PlaybackAmbientLightView()
    private let ambientProcessor = PlaybackAmbientProcessor()
    private let episodeHeaderView = PlaybackEpisodeHeader(reuseIdentifier: nil)
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private var sections: [EpisodeSection] = []
    // Browsing a different group must not change the catalog paths used by playback and retries.
    private var displayedSection = 0
    private var selectedEpisode: IndexPath?
    private var pendingEpisode: IndexPath?
    private var retryOperation: Operation = .catalog
    private var task: Task<Void, Never>?
    private var operationID = UUID()
    private var hasLeft = false

    /// Builds the appropriate destination view controller for a selected search result:
    /// - Returns `SourcePlaybackViewController` when the source supports native episode parsing;
    /// - Returns the in-app WebView directly (skipping the empty native player screen) when native episode parsing is not enabled.
    public static func makeDestinationViewController(
        session: SourceParserSession,
        item: SourceSearchItem,
        onRequestDownload: ((UIViewController, SourcePlaybackDownloadContext) -> Void)? = nil
    ) -> UIViewController {
        guard session.supportsNativeEpisodes else {
            let action = session.makeEpisodesWebViewAction(detailURL: item.detailURL)
            let browser = SourceBrowserViewController(action: action, session: session, stage: .episodes)
            browser.title = item.title
            return browser
        }
        return SourcePlaybackViewController(
            session: session,
            item: item,
            onRequestDownload: onRequestDownload
        )
    }

    public init(
        session: SourceParserSession,
        item: SourceSearchItem,
        onRequestDownload: ((UIViewController, SourcePlaybackDownloadContext) -> Void)? = nil
    ) {
        self.session = session
        self.item = item
        self.onRequestDownload = onRequestDownload
        super.init(nibName: nil, bundle: nil)
        title = item.title
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        task?.cancel()
    }

    public override var title: String? {
        didSet {
            topBarView.title = title
        }
    }

    public override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    public override var shouldAutorotate: Bool { false }
    public override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Self.bottomCanvasColor
        navigationItem.largeTitleDisplayMode = .never
        topBarView.title = title
        updateTopBarLeftItem()
        if onRequestDownload != nil {
            topBarView.rightBarButtonItem = downloadBarButton
        }
        configureViews()
        playerView.onAmbientFrame = { [weak self] frame in
            guard let self else { return }
            guard let frame else {
                self.ambientProcessor.reset()
                self.topBarView.updateAmbientImage(nil)
                self.ambientLightView.updateAmbientImage(nil)
                return
            }
            self.ambientProcessor.process(frame: frame) { [weak self] sample in
                guard let self, !self.hasLeft else { return }
                self.topBarView.updateAmbientImage(sample.topBarImage)
                self.ambientLightView.updateAmbientImage(sample.bottomGlowImage)
            }
        }
        playerView.onRetry = { [weak self] in self?.retry() }
        playerView.onOpenInBrowser = { [weak self] in self?.openInBrowser() }
        playerView.onFailure = { [weak self] message, errorCode in
            guard let self, !self.hasLeft else { return }
            self.playerView.stop()
            if let selected = self.selectedEpisode {
                self.retryOperation = .episode(selected)
                self.selectedEpisode = nil
                self.refreshEpisodeRows(selected)
            }
            let code = (errorCode?.isEmpty == false ? errorCode : nil) ?? "UNKNOWN"
            self.showFailure(code: code)
            BgmSourceModule.logger.e("Native playback failed [\(code)]: \(message)")
        }
        run(.catalog)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
        updateTopBarLeftItem()
        updateTopBarSafeAreaInset()
        setNeedsStatusBarAppearanceUpdate()
        navigationController?.setNeedsStatusBarAppearanceUpdate()
        navigationController?.tabBarController?.setNeedsStatusBarAppearanceUpdate()
        hasLeft = false
        playerView.setVisible(true)
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        playerView.setVisible(false)
        if let navigationController,
           let top = navigationController.topViewController,
           top !== self,
           !(top is SourcePlaybackViewController),
           !(top is SourceOfflinePlayerViewController) {
            navigationController.setNavigationBarHidden(false, animated: animated)
        }
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || navigationController?.isBeingDismissed == true
            || navigationController?.viewControllers.contains(where: { $0 === self }) != true {
            leavePlayback()
        }
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        guard isViewLoaded else { return }
        tableView.contentInset.bottom = view.safeAreaInsets.bottom
        updateTopBarSafeAreaInset()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateTopBarSafeAreaInset()
    }

    private func updateTopBarLeftItem() {
        let isRoot = navigationController == nil || navigationController?.viewControllers.first === self
        if isRoot {
            topBarView.leftBarButtonItem = UIBarButtonItem(
                barButtonSystemItem: .close, target: self, action: #selector(close)
            )
        } else {
            topBarView.leftBarButtonItem = PlaybackNavigationBarView.makeBackBarButtonItem(
                target: self, action: #selector(handleBackTapped)
            )
        }
    }

    private func updateTopBarSafeAreaInset() {
        let topInset: CGFloat
        if let window = view.window, navigationController?.isNavigationBarHidden == false {
            topInset = window.safeAreaInsets.top
        } else {
            topInset = view.safeAreaInsets.top
        }
        topBarView.updateTopSafeAreaInset(topInset)
    }

    @objc private func handleBackTapped() {
        navigationController?.popViewController(animated: true)
    }

    private func configureViews() {
        bottomContainerView.overrideUserInterfaceStyle = .dark
        bottomContainerView.backgroundColor = Self.bottomCanvasColor

        tableView.backgroundColor = .clear
        tableView.separatorColor = Self.listSeparatorColor
        tableView.indicatorStyle = .white
        tableView.contentInsetAdjustmentBehavior = .never
        tableView.contentInset.bottom = view.safeAreaInsets.bottom
        tableView.sectionHeaderTopPadding = 0
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = 44
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 52
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "PlaybackEpisode")
        for subview in [topBarView, playerView, bottomContainerView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        for subview in [ambientLightView, tableView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            bottomContainerView.addSubview(subview)
        }
        // Keep episode controls reachable in short windows without distorting the video itself.
        let aspect = playerView.heightAnchor.constraint(equalTo: playerView.widthAnchor, multiplier: 9.0 / 16.0)
        aspect.priority = .defaultHigh
        NSLayoutConstraint.activate([
            topBarView.topAnchor.constraint(equalTo: view.topAnchor),
            topBarView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topBarView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            playerView.topAnchor.constraint(equalTo: topBarView.bottomAnchor),
            playerView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            playerView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            playerView.heightAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.heightAnchor, multiplier: 0.45),
            aspect,
            bottomContainerView.topAnchor.constraint(equalTo: playerView.bottomAnchor),
            bottomContainerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomContainerView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ambientLightView.topAnchor.constraint(equalTo: bottomContainerView.topAnchor),
            ambientLightView.leadingAnchor.constraint(equalTo: bottomContainerView.leadingAnchor),
            ambientLightView.trailingAnchor.constraint(equalTo: bottomContainerView.trailingAnchor),
            ambientLightView.heightAnchor.constraint(equalToConstant: 180),
            tableView.topAnchor.constraint(equalTo: bottomContainerView.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: bottomContainerView.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: bottomContainerView.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: bottomContainerView.bottomAnchor),
        ])
        updateTopBarSafeAreaInset()
    }

    // MARK: - Line and episode selection

    private func configureLineMenu() {
        guard let firstSection = sections.first else { return }
        displayedSection = 0
        let hasMultipleLines = sections.count > 1
        let actions = sections.enumerated().map { section, group in
            UIAction(title: group.title, state: section == displayedSection ? .on : .off) { [weak self] action in
                guard let self, self.displayedSection != section else { return }
                let oldCount = self.tableView.numberOfRows(inSection: 0)
                self.displayedSection = section
                let newCount = self.sections[section].episodes.count
                self.episodeHeaderView.lineButton.update(
                    title: action.title,
                    hasMultipleLines: self.sections.count > 1
                )
                // Keep the header view and its menu source button intact while UIKit dismisses the menu.
                let oldPaths = (0..<oldCount).map { IndexPath(row: $0, section: 0) }
                let newPaths = (0..<newCount).map { IndexPath(row: $0, section: 0) }
                UIView.performWithoutAnimation {
                    self.tableView.performBatchUpdates {
                        self.tableView.deleteRows(at: oldPaths, with: .none)
                        self.tableView.insertRows(at: newPaths, with: .none)
                    }
                }
                if self.tableView.contentOffset.y != 0 {
                    self.tableView.setContentOffset(.zero, animated: false)
                }
            }
        }
        episodeHeaderView.lineButton.menu = UIMenu(options: .singleSelection, children: actions)
        episodeHeaderView.lineButton.update(title: firstSection.title, hasMultipleLines: hasMultipleLines)
        tableView.reloadData()
        tableView.setContentOffset(.zero, animated: false)
    }

    public func numberOfSections(in tableView: UITableView) -> Int {
        sections.isEmpty ? 0 : 1
    }

    public func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        UITableView.automaticDimension
    }

    public func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        UITableView.automaticDimension
    }

    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        sections.isEmpty ? nil : episodeHeaderView
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[displayedSection].episodes.count
    }

    private func catalogPath(for row: Int) -> IndexPath {
        IndexPath(row: row, section: displayedSection)
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "PlaybackEpisode", for: indexPath)
        let path = catalogPath(for: indexPath.row)
        let title = sections[path.section].episodes[path.row].title
        let playing = selectedEpisode == path
        let pending = pendingEpisode == path

        var content = cell.defaultContentConfiguration()
        content.text = title
        content.textProperties.numberOfLines = 0
        content.textProperties.font = .preferredFont(forTextStyle: playing ? .headline : .body)
        content.textProperties.color = playing || pending ? .tintColor : .label
        content.directionalLayoutMargins.top = 14
        content.directionalLayoutMargins.bottom = 14
        cell.backgroundColor = .clear
        cell.contentConfiguration = content
        cell.configurationUpdateHandler = { cell, state in
            var background = UIBackgroundConfiguration.listGroupedCell()
            background.backgroundColor = (state.isHighlighted || state.isSelected)
                ? Self.episodeCardHighlightedColor
                : Self.episodeCardColor
            cell.backgroundConfiguration = background
        }

        if pending {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.color = .tintColor
            spinner.startAnimating()
            cell.accessoryView = spinner
        } else {
            let symbol = UIImage(
                systemName: playing ? "waveform" : "play.circle",
                withConfiguration: UIImage.SymbolConfiguration(textStyle: .title3)
            )
            let accessory = UIImageView(image: symbol)
            accessory.tintColor = playing ? .tintColor : .secondaryLabel
            cell.accessoryView = accessory
        }
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = title
        cell.accessibilityValue = pending ? "正在解析" : (playing ? "当前播放" : nil)
        cell.accessibilityTraits = playing || pending ? [.button, .selected] : .button
        cell.accessibilityHint = "在上方播放器播放此集"
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        run(.episode(catalogPath(for: indexPath.row)))
    }

    private func refreshEpisodeRows(_ paths: IndexPath?...) {
        // Update only the displayed group's episode rows, including prefetched rows.
        let rows = Set(paths.compactMap { path -> IndexPath? in
            guard let path, path.section == displayedSection else { return nil }
            return IndexPath(row: path.row, section: 0)
        })
        guard !rows.isEmpty else { return }
        UIView.performWithoutAnimation {
            tableView.reconfigureRows(at: Array(rows))
        }
    }

    @objc private func close() {
        leavePlayback()
        dismiss(animated: true)
    }

    /// Pauses active playback without tearing down the player view.
    public func pausePlayback() {
        playerView.pause()
    }

    @objc private func handleDownloadTapped() {
        guard let onRequestDownload, !sections.isEmpty else { return }
        let lineGroups = sections.map {
            SourcePlaybackDownloadContext.LineGroup(title: $0.title, episodes: $0.episodes)
        }
        let context = SourcePlaybackDownloadContext(
            session: session,
            item: item,
            lines: lineGroups,
            currentLineIndex: displayedSection,
            activeEpisode: selectedEpisode ?? pendingEpisode
        )
        onRequestDownload(self, context)
    }

    private func updateDownloadButtonState() {
        guard onRequestDownload != nil else { return }
        downloadBarButton.isEnabled = !sections.isEmpty
    }

    private func leavePlayback() {
        hasLeft = true
        task?.cancel()
        operationID = UUID()
        ambientProcessor.reset()
        topBarView.updateAmbientImage(nil)
        ambientLightView.updateAmbientImage(nil)
        playerView.stop()
    }

    @objc private func retry() { run(retryOperation) }

    private func openInBrowser() {
        guard !hasLeft, let episode = failedEpisode() else { return }
        task?.cancel()
        operationID = UUID()
        playerView.stop()
        let action = session.makeVideoWebViewAction(playPageURL: episode.playPageURL)
        showBrowser(action, title: episode.title, stage: .video, statusMessage: nil)
    }

    private func failedEpisode() -> SourceEpisode? {
        guard case .episode(let indexPath) = retryOperation,
              sections.indices.contains(indexPath.section),
              sections[indexPath.section].episodes.indices.contains(indexPath.row) else {
            return nil
        }
        return sections[indexPath.section].episodes[indexPath.row]
    }

    private func showStatus(
        _ text: String?,
        image: UIImage? = nil,
        canRetry: Bool = false,
        canOpenInBrowser: Bool = false,
        loading: Bool = false
    ) {
        playerView.showStatus(
            text,
            image: image,
            loading: loading,
            canRetry: canRetry,
            canOpenInBrowser: canOpenInBrowser
        )
    }

    private func showFailure(code: String) {
        let canOpenInBrowser = failedEpisode().map {
            ["http", "https"].contains($0.playPageURL.scheme?.lowercased() ?? "")
        } ?? false
        showStatus(
            "加载失败了 (\(code))",
            image: Self.loadFailedImage,
            canRetry: true,
            canOpenInBrowser: canOpenInBrowser
        )
    }

    private static func loadBundledImage(named name: String) -> UIImage? {
        if let image = UIImage(named: "\(name).png", in: .module, compatibleWith: nil) {
            return image
        }
        guard let url = Bundle.module.url(forResource: name, withExtension: "png") else {
            return nil
        }
        return UIImage(contentsOfFile: url.path)
    }

    private static func failureCode(for error: Error) -> String {
        if let parserError = error as? SourceParserError {
            switch parserError {
            case .networkFailure: return "NETWORK_ERROR"
            case .httpRequestLimitExceeded: return "HTTP_LIMIT"
            case .scriptExecutionFailed: return "SCRIPT_ERROR"
            case .invalidScriptOutput: return "INVALID_OUTPUT"
            case .invalidRequestConfiguration: return "INVALID_REQUEST"
            case .featureNotConfigured: return "UNSUPPORTED_FEATURE"
            case .cookieVerificationNotConfigured: return "COOKIE_UNCONFIGURED"
            case .storageFailure: return "STORAGE_ERROR"
            case .headlessWebViewExecutionFailed: return "HEADLESS_ERROR"
            case .headlessWebViewTimedOut: return "HEADLESS_TIMEOUT"
            default: return "PARSER_ERROR"
            }
        }
        if let moduleError = error as? SourceModuleError {
            switch moduleError {
            case .parserError(let underlying):
                return failureCode(for: underlying)
            case .networkFailure:
                return "NETWORK_ERROR"
            case .invalidURL:
                return "INVALID_URL"
            default:
                return "SOURCE_ERROR"
            }
        }
        let nsError = error as NSError
        return "\(nsError.code)"
    }

    private func run(_ operation: Operation, allowsVerification: Bool = true) {
        guard !hasLeft else { return }
        task?.cancel()
        let id = UUID()
        operationID = id
        retryOperation = operation
        switch operation {
        case .catalog:
            showStatus("正在加载线路与选集…", loading: true)
        case .episode(let indexPath):
            let previous = pendingEpisode ?? selectedEpisode
            playerView.stop()
            selectedEpisode = nil
            pendingEpisode = indexPath
            refreshEpisodeRows(previous, indexPath)
            showStatus("正在解析：\(sections[indexPath.section].episodes[indexPath.row].title)…", loading: true)
        }
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.operationID == id, let pending = self.pendingEpisode {
                    self.pendingEpisode = nil
                    self.refreshEpisodeRows(pending)
                }
            }
            do {
                switch operation {
                case .catalog:
                    let outcome = try await self.session.fetchEpisodes(detailURL: self.item.detailURL)
                    try Task.checkCancellation()
                    guard self.operationID == id, !self.hasLeft else { return }
                    switch outcome {
                    case .catalog(let catalog):
                        self.sections = catalog.lines.enumerated().flatMap { lineIndex, line in
                            line.groups.compactMap { group -> EpisodeSection? in
                                guard !group.episodes.isEmpty else { return nil }
                                let lineName = line.name.flatMap { $0.isEmpty ? nil : $0 } ?? "线路 \(lineIndex + 1)"
                                let heading = [lineName, group.name].compactMap { $0 }.filter { !$0.isEmpty }
                                return EpisodeSection(title: heading.joined(separator: " · "), episodes: group.episodes)
                            }
                        }
                        if self.sections.isEmpty {
                            self.updateDownloadButtonState()
                            self.tableView.reloadData()
                            self.showStatus("该搜索源未返回剧集，请返回选择其他结果或搜索源。")
                        } else {
                            self.updateDownloadButtonState()
                            self.configureLineMenu()
                            self.showStatus("播放器将在用户选集后进行加载", image: Self.selectEpisodeImage)
                        }
                    case .openInBrowser(let action):
                        self.showBrowser(action, title: self.item.title, stage: .episodes)
                    case .requiresCookieVerification(let challenge):
                        self.verify(challenge, retrying: operation, allowed: allowsVerification)
                    }
                case .episode(let indexPath):
                    let episode = self.sections[indexPath.section].episodes[indexPath.row]
                    let outcome = try await self.session.resolveVideo(playPageURL: episode.playPageURL)
                    try Task.checkCancellation()
                    guard self.operationID == id, !self.hasLeft else { return }
                    switch outcome {
                    case .stream(let stream):
                        guard let scheme = stream.url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
                            BgmSourceModule.logger.w("Unsupported video URL scheme: \(stream.url.absoluteString)")
                            self.showFailure(code: "UNSUPPORTED_URL")
                            return
                        }
                        var headers = stream.headers
                        if !headers.keys.contains(where: { $0.caseInsensitiveCompare("User-Agent") == .orderedSame }) {
                            headers["User-Agent"] = self.session.package.manifest.features.video?.userAgent
                                ?? self.session.package.manifest.userAgent ?? BgmSourceParser.defaultUserAgent
                        }
                        // The source's explicit Cookie header takes precedence over its isolated cookie store.
                        let hasCookieHeader = headers.keys.contains { $0.caseInsensitiveCompare("Cookie") == .orderedSame }
                        let cookies = hasCookieHeader ? [] : self.session.store.cookies(matching: stream.url).compactMap {
                            $0.toHTTPCookie(fallbackURL: stream.url)
                        }
                        self.selectedEpisode = indexPath
                        let playURL = URLRewriteCenter.rewrite(stream.url)
                        self.playerView.play(
                            url: playURL, headers: headers, cookies: cookies,
                            title: "\(self.item.title) · \(episode.title)"
                        )
                        self.showStatus(nil)
                    case .openInBrowser(let action):
                        self.showBrowser(action, title: episode.title, stage: .video)
                    case .requiresCookieVerification(let challenge):
                        self.verify(challenge, retrying: operation, allowed: allowsVerification)
                    }
                }
            } catch {
                guard !Task.isCancelled, self.operationID == id, !self.hasLeft else { return }
                BgmSourceModule.logger.e("Playback source operation failed", error: error)
                self.showFailure(code: Self.failureCode(for: error))
            }
        }
    }

    private func showBrowser(
        _ action: SourceBrowserNavigationAction,
        title: String,
        stage: SourceWebViewFallbackStage,
        statusMessage: String? = "此搜索源需要网页观看，可返回后选择其他线路。"
    ) {
        guard let scheme = action.url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            showStatus("该搜索源返回了不支持的网页链接。", canRetry: true)
            return
        }
        guard navigationController?.topViewController === self else { return }
        if let statusMessage {
            showStatus(statusMessage, canRetry: true)
        }
        let browser = SourceBrowserViewController(action: action, session: session, stage: stage)
        browser.title = title
        navigationController?.pushViewController(browser, animated: true)
    }

    private func verify(_ challenge: SourceCookieChallenge, retrying operation: Operation, allowed: Bool) {
        guard navigationController?.topViewController === self else { return }
        showStatus(allowed ? "需要完成安全验证后才能继续。" : "搜索源仍要求安全验证，请点击重试继续验证。", canRetry: true)
        guard allowed else { return }
        let verificationID = operationID
        let controller = SourceCookieVerificationViewController(
            session: session, challenge: challenge
        ) { [weak self] succeeded in
            guard let self, succeeded, self.operationID == verificationID, !self.hasLeft,
                  self.navigationController?.topViewController === self else { return }
            self.run(operation, allowsVerification: false)
        }
        let navigation = UINavigationController(rootViewController: controller)
        navigation.modalPresentationStyle = .fullScreen
        navigation.isModalInPresentation = true
        present(navigation, animated: true)
    }
}

private final class PlaybackEpisodeHeader: UITableViewHeaderFooterView {
    let lineButton = PlaybackLineButton()

    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        backgroundConfiguration = .clear()
        isAccessibilityElement = false

        let title = UILabel()
        title.text = "选择集数"
        title.font = .preferredFont(forTextStyle: .footnote)
        title.adjustsFontForContentSizeCategory = true
        title.textColor = .secondaryLabel
        title.accessibilityTraits.insert(.header)
        title.setContentHuggingPriority(.required, for: .horizontal)
        title.setContentCompressionResistancePriority(.required, for: .horizontal)
        title.translatesAutoresizingMaskIntoConstraints = false

        lineButton.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(title)
        contentView.addSubview(lineButton)
        let titleTop = title.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 22)
        titleTop.priority = .defaultHigh
        let titleBottom = title.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10)
        titleBottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            titleTop,
            titleBottom,
            title.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 22),
            title.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            title.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -10),
            lineButton.leadingAnchor.constraint(greaterThanOrEqualTo: title.trailingAnchor, constant: 12),
            lineButton.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            lineButton.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            lineButton.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 14),
            lineButton.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -2),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

private final class PlaybackLineButton: UIButton {
    private let value = UILabel()
    private let chevron = UIImageView(image: UIImage(
        systemName: "chevron.down",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
    ))

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        showsMenuAsPrimaryAction = true

        value.font = .preferredFont(forTextStyle: .body)
        value.adjustsFontForContentSizeCategory = true
        value.numberOfLines = 1
        value.lineBreakMode = .byTruncatingMiddle
        value.textAlignment = .right
        value.isUserInteractionEnabled = false
        value.setContentHuggingPriority(.required, for: .horizontal)
        value.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        value.translatesAutoresizingMaskIntoConstraints = false
        addSubview(value)

        chevron.isUserInteractionEnabled = false
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        chevron.translatesAutoresizingMaskIntoConstraints = false
        addSubview(chevron)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
            value.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            value.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            value.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            chevron.leadingAnchor.constraint(equalTo: value.trailingAnchor, constant: 5),
            chevron.trailingAnchor.constraint(equalTo: trailingAnchor),
            chevron.centerYAnchor.constraint(equalTo: value.centerYAnchor),
        ])
        accessibilityLabel = "选择线路"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
    }

    func update(title: String, hasMultipleLines: Bool) {
        let color: UIColor = hasMultipleLines ? .tintColor : .white
        value.text = title
        value.textColor = color
        chevron.tintColor = color
        accessibilityValue = title
        accessibilityHint = hasMultipleLines ? "显示可选线路和分组" : "当前仅有一条可用线路"
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.55 : 1.0 }
    }
}
#endif
