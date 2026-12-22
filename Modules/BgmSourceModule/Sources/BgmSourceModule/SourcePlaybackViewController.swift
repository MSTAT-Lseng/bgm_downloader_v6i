#if canImport(UIKit) && canImport(WebKit)
import BgmCore
import BgmSourceParser
import UIKit

/// A standalone playback screen with a persistent native player and grouped episode grids.
public final class SourcePlaybackViewController: UIViewController, UICollectionViewDataSource,
    UICollectionViewDelegateFlowLayout {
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

    private let session: SourceParserSession
    private let item: SourceSearchItem
    private let playerView = SourceNativePlayerView()
    private var sections: [EpisodeSection] = []
    private var selectedEpisode: IndexPath?
    private var pendingEpisode: IndexPath?
    private var retryOperation: Operation = .catalog
    private var task: Task<Void, Never>?
    private var operationID = UUID()
    private var browserToFlush: SourceBrowserViewController?
    private var hasLeft = false
    private var episodeSizeCache: [String: CGSize] = [:]
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())

    /// Builds the appropriate destination view controller for a selected search result:
    /// - Returns `SourcePlaybackViewController` when the source supports native episode parsing;
    /// - Returns the in-app WebView directly (skipping the empty native player screen) when native episode parsing is not enabled.
    public static func makeDestinationViewController(
        session: SourceParserSession,
        item: SourceSearchItem
    ) -> UIViewController {
        guard session.supportsNativeEpisodes else {
            let action = session.makeEpisodesWebViewAction(detailURL: item.detailURL)
            let browser = SourceBrowserViewController(action: action, session: session, stage: .episodes)
            browser.title = item.title
            return browser
        }
        return SourcePlaybackViewController(session: session, item: item)
    }

    public init(session: SourceParserSession, item: SourceSearchItem) {
        self.session = session
        self.item = item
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

    public override var shouldAutorotate: Bool { false }
    public override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        navigationItem.largeTitleDisplayMode = .never
        if navigationController?.viewControllers.first === self {
            navigationItem.leftBarButtonItem = UIBarButtonItem(
                barButtonSystemItem: .close, target: self, action: #selector(close)
            )
        }
        configureViews()
        playerView.onRetry = { [weak self] in self?.retry() }
        playerView.onOpenInBrowser = { [weak self] in self?.openInBrowser() }
        playerView.onFailure = { [weak self] message, errorCode in
            guard let self, !self.hasLeft else { return }
            self.playerView.stop()
            if let selected = self.selectedEpisode { self.retryOperation = .episode(selected) }
            self.selectedEpisode = nil
            self.collectionView.reloadData()
            let code = (errorCode?.isEmpty == false ? errorCode : nil) ?? "UNKNOWN"
            self.showFailure(code: code)
            BgmSourceModule.logger.e("Native playback failed [\(code)]: \(message)")
        }
        run(.catalog)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        hasLeft = false
        playerView.setVisible(true)
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        playerView.setVisible(false)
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
        collectionView.contentInset.bottom = view.safeAreaInsets.bottom
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            episodeSizeCache.removeAll()
            collectionView.collectionViewLayout.invalidateLayout()
        }
    }

    private func configureViews() {
        collectionView.backgroundColor = .systemGroupedBackground
        collectionView.contentInsetAdjustmentBehavior = .never
        // Add scrollable space after the final episode while keeping the grid edge-to-edge.
        collectionView.contentInset.bottom = view.safeAreaInsets.bottom
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(EpisodeCell.self, forCellWithReuseIdentifier: EpisodeCell.reuseIdentifier)
        collectionView.register(
            EpisodeHeader.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: EpisodeHeader.reuseIdentifier
        )
        for subview in [playerView, collectionView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        // Keep episode controls reachable in short windows without distorting the video itself.
        let aspect = playerView.heightAnchor.constraint(equalTo: playerView.widthAnchor, multiplier: 9.0 / 16.0)
        aspect.priority = .defaultHigh
        NSLayoutConstraint.activate([
            playerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            playerView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            playerView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            playerView.heightAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.heightAnchor, multiplier: 0.45),
            aspect,
            collectionView.topAnchor.constraint(equalTo: playerView.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func makeLayout() -> UICollectionViewLayout {
        // Episodes flow horizontally and wrap onto a new line whenever the next one no longer fits.
        let layout = LeftAlignedFlowLayout()
        layout.sectionInset = UIEdgeInsets(top: 0, left: Self.sectionInset, bottom: 0, right: Self.sectionInset)
        layout.minimumInteritemSpacing = Self.episodeSpacing
        layout.minimumLineSpacing = Self.episodeSpacing
        layout.headerReferenceSize = CGSize(width: 0, height: Self.minimumHeaderHeight)
        return layout
    }

    public func collectionView(
        _ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        guard sections.indices.contains(indexPath.section),
              sections[indexPath.section].episodes.indices.contains(indexPath.item) else {
            return CGSize(width: EpisodeCell.minimumWidth, height: EpisodeCell.height)
        }
        let title = sections[indexPath.section].episodes[indexPath.item].title
        let available = max(
            EpisodeCell.minimumWidth,
            collectionView.bounds.width - Self.sectionInset * 2
        )
        let key = "\(Int(available.rounded()))|\(traitCollection.preferredContentSizeCategory.rawValue)|\(title)"
        if let cached = episodeSizeCache[key] { return cached }
        let font = UIFont.preferredFont(forTextStyle: .subheadline)
        let textWidth = (title as NSString).size(withAttributes: [.font: font]).width
        // A single episode never takes more than one line; overlong titles are truncated.
        let width = min(max(ceil(textWidth) + EpisodeCell.horizontalPadding * 2, EpisodeCell.minimumWidth), available)
        let size = CGSize(
            width: width,
            height: max(EpisodeCell.height, ceil(font.lineHeight) + EpisodeCell.verticalPadding * 2)
        )
        episodeSizeCache[key] = size
        return size
    }

    public func collectionView(
        _ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
        referenceSizeForHeaderInSection section: Int
    ) -> CGSize {
        CGSize(width: collectionView.bounds.width, height: Self.minimumHeaderHeight)
    }

    private static let sectionInset: CGFloat = 14
    private static let episodeSpacing: CGFloat = 6
    private static let minimumHeaderHeight: CGFloat = 52

    public func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }

    public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].episodes.count
    }

    public func collectionView(
        _ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: EpisodeCell.reuseIdentifier, for: indexPath)
        if let cell = cell as? EpisodeCell {
            cell.configure(
                title: sections[indexPath.section].episodes[indexPath.item].title,
                playing: selectedEpisode == indexPath,
                pending: pendingEpisode == indexPath
            )
        }
        return cell
    }

    public func collectionView(
        _ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath
    ) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind, withReuseIdentifier: EpisodeHeader.reuseIdentifier, for: indexPath
        )
        if let header = header as? EpisodeHeader {
            header.configure(title: sections[indexPath.section].title) { [weak self] in
                self?.playLine(in: indexPath.section)
            }
        }
        return header
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        run(.episode(indexPath))
    }

    private func playLine(in section: Int) {
        guard sections.indices.contains(section), !sections[section].episodes.isEmpty else { return }
        let episodes = sections[section].episodes
        let current = selectedEpisode ?? pendingEpisode
        let currentEpisode = current.map { sections[$0.section].episodes[$0.item] }
        // Prefer the same episode title when changing routes, otherwise start the route's first episode.
        let index = currentEpisode.flatMap { playing in episodes.firstIndex { $0.title == playing.title } } ?? 0
        run(.episode(IndexPath(item: index, section: section)))
    }

    @objc private func close() {
        leavePlayback()
        dismiss(animated: true)
    }

    private func leavePlayback() {
        hasLeft = true
        task?.cancel()
        operationID = UUID()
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
              sections[indexPath.section].episodes.indices.contains(indexPath.item) else {
            return nil
        }
        return sections[indexPath.section].episodes[indexPath.item]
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
            playerView.stop()
            selectedEpisode = nil
            pendingEpisode = indexPath
            collectionView.reloadData()
            showStatus("正在解析：\(sections[indexPath.section].episodes[indexPath.item].title)…", loading: true)
        }
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.operationID == id {
                    self.pendingEpisode = nil
                    self.collectionView.reloadData()
                }
            }
            do {
                if let browser = self.browserToFlush {
                    await browser.flushCookies()
                    try Task.checkCancellation()
                    self.browserToFlush = nil
                }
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
                        self.collectionView.reloadData()
                        if self.sections.isEmpty {
                            self.showStatus("该搜索源未返回剧集，请返回选择其他结果或搜索源。")
                        } else {
                            self.showStatus("播放器将在用户选集后进行加载", image: Self.selectEpisodeImage)
                        }
                    case .openInBrowser(let action):
                        self.showBrowser(action, title: self.item.title, stage: .episodes)
                    case .requiresCookieVerification(let challenge):
                        self.verify(challenge, retrying: operation, allowed: allowsVerification)
                    }
                case .episode(let indexPath):
                    let episode = self.sections[indexPath.section].episodes[indexPath.item]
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
        browserToFlush = browser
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

private final class EpisodeCell: UICollectionViewCell {
    static let reuseIdentifier = "PlaybackEpisode"
    static let minimumWidth: CGFloat = 56
    static let height: CGFloat = 44
    static let horizontalPadding: CGFloat = 14
    static let verticalPadding: CGFloat = 6

    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        contentView.addSubview(label)
        contentView.layer.cornerRadius = 10
        contentView.layer.borderWidth = 1
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Self.verticalPadding),
            label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Self.verticalPadding),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.horizontalPadding),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Self.horizontalPadding),
        ])
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String, playing: Bool, pending: Bool) {
        label.text = title
        contentView.backgroundColor = playing || pending ? .tertiarySystemGroupedBackground : .secondarySystemGroupedBackground
        contentView.layer.borderColor = (playing || pending ? tintColor : .separator).cgColor
        accessibilityLabel = title
        accessibilityValue = pending ? "正在解析" : (playing ? "当前播放" : nil)
        accessibilityTraits = playing || pending ? [.button, .selected] : .button
        accessibilityHint = "在上方播放器播放此集"
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        contentView.layer.borderColor = (accessibilityTraits.contains(.selected) ? tintColor : .separator).cgColor
    }

    override var isHighlighted: Bool {
        didSet { contentView.alpha = isHighlighted ? 0.6 : 1 }
    }
}

private final class EpisodeHeader: UICollectionReusableView {
    static let reuseIdentifier = "PlaybackLine"
    static let verticalPadding: CGFloat = 4
    // Headers span the full collection width, so they carry their own horizontal inset.
    static let horizontalInset: CGFloat = 14

    private let button = UIButton(type: .system)
    private var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.numberOfLines = 1
        button.titleLabel?.lineBreakMode = .byTruncatingTail
        button.contentHorizontalAlignment = .leading
        button.setTitleColor(.label, for: .normal)
        button.setImage(UIImage(systemName: "play.circle"), for: .normal)
        button.addTarget(self, action: #selector(tap), for: .touchUpInside)
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.horizontalInset),
            button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.horizontalInset),
            button.topAnchor.constraint(equalTo: topAnchor, constant: Self.verticalPadding),
            button.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.verticalPadding),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String, onTap: @escaping () -> Void) {
        UIView.performWithoutAnimation {
            button.setTitle("  \(title)", for: .normal)
            button.layoutIfNeeded()
        }
        button.accessibilityLabel = title
        button.accessibilityHint = "切换到此线路并开始播放"
        self.onTap = onTap
    }

    @objc private func tap() { onTap?() }
}

/// Keeps every wrapped line flush to the leading edge.
private final class LeftAlignedFlowLayout: UICollectionViewFlowLayout {
    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        // Query the full width so partially visible lines are still laid out from their first item.
        let fullWidth = CGRect(
            x: 0, y: rect.minY, width: collectionViewContentSize.width, height: rect.height
        )
        guard let attributes = super.layoutAttributesForElements(in: fullWidth) else { return nil }
        return align(attributes).filter { $0.frame.intersects(rect) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard let attribute = super.layoutAttributesForItem(at: indexPath) else { return nil }
        let row = CGRect(x: 0, y: attribute.frame.minY, width: collectionViewContentSize.width, height: 1)
        guard let attributes = super.layoutAttributesForElements(in: row) else { return attribute }
        return align(attributes).first { $0.indexPath == indexPath } ?? attribute
    }

    private func align(_ attributes: [UICollectionViewLayoutAttributes]) -> [UICollectionViewLayoutAttributes] {
        var lineStart: CGFloat = sectionInset.left
        var previous: UICollectionViewLayoutAttributes?
        for attribute in attributes {
            guard attribute.representedElementCategory == .cell else { continue }
            // A new wrapped line begins whenever the flow layout moves to a new row.
            if let previous, abs(attribute.frame.minY - previous.frame.minY) > 0.5
                || attribute.frame.minX <= previous.frame.minX {
                lineStart = sectionInset.left
            }
            attribute.frame.origin.x = lineStart
            lineStart = attribute.frame.maxX + minimumInteritemSpacing
            previous = attribute
        }
        return attributes
    }
}
#endif
