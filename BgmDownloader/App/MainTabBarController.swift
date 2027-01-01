import BgmCalendar
import BgmComments
import BgmDownload
import BgmFavorite
import BgmImportExport
import BgmLogger
import BgmOnboarding
import BgmSearch
import BgmSettings
import BgmSourceModule
import BgmSourceParser
import BgmSubjectDetail
import BgmURLRewrite
import UIKit

/// Root tab bar controller: calendar / favorites / sources / settings.
final class MainTabBarController: UITabBarController {
    private static let logger = BgmLogger.module("App")

    private let favoriteStore = FavoriteStore()
    private let sourceModuleStore = SourceModuleStore()
    private let subjectDetailClient = SubjectDetailClient()
    private let downloadManager = DownloadManager(playbackPreferences: .shared)
    private let onboardingPreferences: OnboardingPreferences = .shared
    var onOnboardingFinished: (() -> Void)?
    private weak var favoritesViewController: FavoritesViewController?
    private weak var sourcesViewController: SourceManagementViewController?
    private lazy var importExportCoordinator = ImportExportCoordinator(
        service: ImportExportService(
            favoriteStore: favoriteStore,
            sourceModuleStore: sourceModuleStore,
            urlRewriteStore: .shared
        ),
        onImportFinished: { [weak self] _ in
            self?.favoritesViewController?.reloadFavorites()
            self?.sourcesViewController?.reloadSources()
        }
    )

    override var childForStatusBarStyle: UIViewController? {
        selectedViewController
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        downloadManager.setStreamResolver(makeDownloadStreamResolver())
        viewControllers = [
            makeCalendarTab(),
            makeFavoritesTab(),
            makeSourcesTab(),
            makeSettingsTab(),
        ]
        Self.logger.v("MainTabBarController initialized with 4 root tabs")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        ensureOnboardingPresentedIfNeeded()
    }

    /// Presents the mandatory first-launch onboarding sheet when initialization is incomplete.
    func ensureOnboardingPresentedIfNeeded() {
        guard !onboardingPreferences.hasCompletedOnboarding,
              viewIfLoaded?.window != nil,
              presentedViewController == nil else {
            return
        }
        let onboardingVC = OnboardingViewController(
            preferences: onboardingPreferences,
            installedModulesProvider: makeInstalledPresetModulesProvider(),
            installModule: makePresetModuleInstaller(),
            onDidInstallModules: { [weak self] in
                self?.sourcesViewController?.reloadSources()
            },
            onFinished: { [weak self] in
                let callback = self?.onOnboardingFinished
                self?.onOnboardingFinished = nil
                callback?()
            }
        )
        onboardingVC.modalPresentationStyle = .pageSheet
        onboardingVC.isModalInPresentation = true
        if let sheet = onboardingVC.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = false
        }
        Self.logger.i("Presenting mandatory first-launch onboarding sheet")
        present(onboardingVC, animated: true)
    }

    func reloadInstalledSources() {
        sourcesViewController?.reloadSources()
    }

    private func makePresetModuleInstaller() -> OnboardingViewController.ModuleInstaller {
        let store = sourceModuleStore
        let updateClient = SourceUpdateClient()
        return { item in
            guard let url = item.resolvedDownloadURL else {
                throw PresetModuleError.invalidDownloadURL(item.download)
            }
            _ = try await updateClient.downloadAndInstall(
                from: url,
                expectedPackageName: item.package,
                in: store
            )
        }
    }

    private func makeInstalledPresetModulesProvider() -> InstalledPresetModulesProvider {
        let store = sourceModuleStore
        return {
            let records = (try? await store.listSources()) ?? []
            var map: [String: InstalledPresetModuleInfo] = [:]
            map.reserveCapacity(records.count)
            for record in records {
                map[record.packageName] = InstalledPresetModuleInfo(
                    package: record.packageName,
                    versionName: record.versionName,
                    versionCode: record.versionCode
                )
            }
            return map
        }
    }

    private func presentRecommendedSourcesSheet() {
        guard let presenter = sourcesViewController,
              presenter.presentedViewController == nil else {
            return
        }
        let sheetController = PresetModulesViewController(
            installedModulesProvider: makeInstalledPresetModulesProvider(),
            installModule: makePresetModuleInstaller(),
            onDidInstallModules: { [weak self] in
                self?.sourcesViewController?.reloadSources()
            }
        )
        sheetController.modalPresentationStyle = .pageSheet
        if let sheet = sheetController.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        Self.logger.i("Presenting standalone recommended source modules sheet")
        presenter.present(sheetController, animated: true)
    }

    private func makeCalendarTab() -> UINavigationController {
        weak var calendarNavigation: UINavigationController?
        let calendarViewController = CalendarViewController(
            onSelectSubject: { [weak self] subject in
                guard let self else { return }
                let preview = SubjectDetailPreview(
                    title: subject.displayTitle,
                    coverURL: subject.preferredCoverURL,
                    airDate: subject.airDate,
                    ratingScore: subject.rating?.score,
                    ratingTotal: subject.rating?.total
                )
                let detailViewController = self.makeSubjectDetailViewController(
                    subjectID: subject.id,
                    preview: preview,
                    initialFavoriteEntry: nil
                )
                Self.logger.v("Navigating from Calendar to subject \(subject.id)")
                calendarNavigation?.pushViewController(detailViewController, animated: true)
            },
            onSearchKeyword: { [weak self] keyword in
                guard let self else { return }
                Self.logger.i("Searching Bangumi for keyword \"\(keyword)\"")
                let resultsViewController = SearchResultsViewController(keyword: keyword) { [weak self] result in
                    guard let self else { return }
                    let preview = SubjectDetailPreview(
                        title: result.displayTitle,
                        coverURL: result.preferredCoverURL,
                        airDate: result.date,
                        ratingScore: result.rating?.score,
                        ratingTotal: result.rating?.total
                    )
                    let detailViewController = self.makeSubjectDetailViewController(
                        subjectID: result.id,
                        preview: preview,
                        initialFavoriteEntry: nil
                    )
                    Self.logger.v("Navigating from Search to subject \(result.id)")
                    calendarNavigation?.pushViewController(detailViewController, animated: true)
                }
                calendarNavigation?.pushViewController(resultsViewController, animated: true)
            }
        )
        let navigation = makeTab(
            rootViewController: calendarViewController,
            title: "日历",
            icon: "calendar"
        )
        calendarNavigation = navigation
        return navigation
    }

    private func makeSourcesTab() -> UINavigationController {
        let sourcesViewController = SourceManagementViewController(
            store: sourceModuleStore,
            onInstallRecommendedSources: { [weak self] in
                self?.presentRecommendedSourcesSheet()
            }
        )
        self.sourcesViewController = sourcesViewController
        return makeTab(rootViewController: sourcesViewController, title: "源", icon: "globe")
    }

    private func makeSettingsTab() -> UINavigationController {
        weak var settingsRef: SettingsViewController?
        let importExportActions = SettingsViewController.ImportExportActions(
            onExport: { [weak self] in
                guard let self, let presenter = settingsRef else { return }
                self.importExportCoordinator.exportArchive(from: presenter)
            },
            onImport: { [weak self] in
                guard let self, let presenter = settingsRef else { return }
                self.importExportCoordinator.importArchive(from: presenter)
            }
        )
        let miscActions = SettingsViewController.MiscActions(
            onOpenURLRewrite: {
                guard let presenter = settingsRef else { return }
                presenter.navigationController?.pushViewController(
                    URLRewriteListViewController(store: .shared),
                    animated: true
                )
            },
            onClearWebViewCache: {
                try await SourceWebViewDataStore.shared.clearAllData()
            }
        )
        let settingsViewController = SettingsViewController(
            officialWebsiteURL: URL(string: "https://mstat.top/bgm_downloader/")!,
            importExportActions: importExportActions,
            miscActions: miscActions
        )
        settingsRef = settingsViewController
        return makeTab(rootViewController: settingsViewController, title: "设置", icon: "gearshape")
    }

    private func makeFavoritesTab() -> UINavigationController {
        weak var favoritesNavigation: UINavigationController?
        let detailClient = subjectDetailClient

        let favoritesVC = FavoritesViewController(
            store: favoriteStore,
            metadataLoader: { subjectID in
                let detail = try await detailClient.fetchSubject(id: subjectID)
                return FavoriteSubjectMetadata(
                    title: detail.displayTitle,
                    coverURL: detail.preferredCoverURL,
                    airDate: detail.date,
                    ratingScore: detail.rating.score,
                    ratingTotal: detail.rating.total
                )
            },
            onSelectFavorite: { [weak self] entry, metadata in
                guard let self else { return }
                let preview = metadata.map {
                    SubjectDetailPreview(
                        title: $0.title,
                        coverURL: $0.coverURL,
                        airDate: $0.airDate,
                        ratingScore: $0.ratingScore,
                        ratingTotal: $0.ratingTotal
                    )
                }
                let detailViewController = self.makeSubjectDetailViewController(
                    subjectID: entry.subjectID,
                    preview: preview,
                    initialFavoriteEntry: entry
                )
                Self.logger.v("Navigating from Favorites to subject \(entry.subjectID)")
                favoritesNavigation?.pushViewController(detailViewController, animated: true)
            },
            onOpenDownloads: { [weak self] in
                guard let self else { return }
                Self.logger.v("Navigating from Favorites to Downloads")
                favoritesNavigation?.pushViewController(self.makeDownloadListViewController(), animated: true)
            }
        )
        favoritesViewController = favoritesVC

        let navigation = makeTab(
            rootViewController: favoritesVC,
            title: "收藏",
            icon: "star"
        )
        favoritesNavigation = navigation
        return navigation
    }

    private func makeSubjectDetailViewController(
        subjectID: Int,
        preview: SubjectDetailPreview?,
        initialFavoriteEntry: FavoriteEntry?
    ) -> SubjectDetailViewController {
        let store = favoriteStore
        weak var detailViewControllerRef: SubjectDetailViewController?

        let detailViewController = SubjectDetailViewController(
            subjectID: subjectID,
            preview: preview,
            client: subjectDetailClient,
            initialFavoriteState: Self.makeFavoriteButtonState(for: initialFavoriteEntry),
            favoriteStateProvider: {
                let entry = try? await store.favorite(forSubjectID: subjectID)
                return Self.makeFavoriteButtonState(for: entry)
            },
            onFavoriteTapped: { [weak self] detail in
                guard let self, let detailVC = detailViewControllerRef else { return }
                self.presentFavoriteEditor(
                    from: detailVC,
                    subjectID: subjectID,
                    detail: detail,
                    preview: preview
                )
            },
            onWatchTapped: { [weak self] detail in
                guard let self, let detailVC = detailViewControllerRef,
                      let navigation = detailVC.navigationController,
                      navigation.topViewController === detailVC,
                      detailVC.presentedViewController == nil else { return }
                let keyword = detail?.displayTitle ?? preview?.title ?? ""
                Self.logger.i("Opening watch sheet for subject \(subjectID) (keyword=\(keyword))")
                let watchController = SourceWatchViewController(
                    keyword: keyword,
                    store: self.sourceModuleStore
                )
                let sheetNavigation = UINavigationController(rootViewController: watchController)
                let dismissSheetAndPush: (UIViewController) -> Void = { [weak detailVC, weak navigation, weak sheetNavigation] destination in
                    guard let detailVC, let navigation, let sheetNavigation,
                          navigation.topViewController === detailVC,
                          detailVC.presentedViewController === sheetNavigation,
                          !sheetNavigation.isBeingDismissed else { return }
                    sheetNavigation.dismiss(animated: true) { [weak detailVC, weak navigation] in
                        guard let detailVC, let navigation,
                              navigation.topViewController === detailVC,
                              detailVC.presentedViewController == nil else { return }
                        navigation.pushViewController(destination, animated: true)
                    }
                }
                watchController.onSelectResult = { [weak self] session, item in
                    let destination = SourcePlaybackViewController.makeDestinationViewController(
                        session: session,
                        item: item,
                        onRequestDownload: { [weak self] playbackVC, context in
                            self?.presentDownloadSelectionSheet(from: playbackVC, context: context)
                        }
                    )
                    dismissSheetAndPush(destination)
                }
                watchController.onOpenWebView = { browser in
                    dismissSheetAndPush(browser)
                }
                self.configureAdaptiveGlassSheet(sheetNavigation, expandedBackgroundColor: .systemGroupedBackground)
                detailVC.present(sheetNavigation, animated: true)
            }
        )
        detailViewControllerRef = detailViewController

        let commentsView = CommentsSectionView(subjectID: subjectID)
        commentsView.onOpenUserProfile = { url in
            Self.logger.v("Opening commenter profile URL: \(url.absoluteString)")
            UIApplication.shared.open(url)
        }
        detailViewController.commentsView = commentsView
        detailViewController.onCommentsViewportChanged = { [weak commentsView] scrollView in
            commentsView?.loadMoreIfNeeded(in: scrollView)
        }
        return detailViewController
    }

    private func presentFavoriteEditor(
        from detailViewController: SubjectDetailViewController,
        subjectID: Int,
        detail: SubjectDetail?,
        preview: SubjectDetailPreview?
    ) {
        guard detailViewController.presentedViewController == nil else { return }
        let store = favoriteStore

        Task { @MainActor [weak self, weak detailViewController] in
            guard let self, let detailViewController else { return }
            let existingEntry: FavoriteEntry?
            do {
                existingEntry = try await store.favorite(forSubjectID: subjectID)
            } catch {
                Self.logger.e("Failed to read favorite entry for subject \(subjectID)", error: error)
                let alert = UIAlertController(
                    title: "读取收藏失败",
                    message: error.localizedDescription,
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: "好", style: .default))
                detailViewController.present(alert, animated: true)
                return
            }

            guard detailViewController.presentedViewController == nil else { return }

            let subjectTitle = detail?.displayTitle ?? preview?.title
            let editor = FavoriteEditorViewController(
                subjectID: subjectID,
                subjectTitle: subjectTitle,
                existingEntry: existingEntry,
                store: store,
                onDidSave: { [weak self, weak detailViewController] savedEntry in
                    detailViewController?.updateFavoriteState(Self.makeFavoriteButtonState(for: savedEntry))
                    if let metadata = Self.makeFavoriteMetadata(detail: detail, preview: preview) {
                        self?.favoritesViewController?.updateCachedMetadata(metadata, forSubjectID: subjectID)
                    }
                    self?.favoritesViewController?.reloadFavorites()
                },
                onDidRemove: { [weak self, weak detailViewController] in
                    detailViewController?.updateFavoriteState(.notFavorited)
                    self?.favoritesViewController?.reloadFavorites()
                }
            )

            let sheetNavigation = UINavigationController(rootViewController: editor)
            self.configureAdaptiveGlassSheet(sheetNavigation, expandedBackgroundColor: .systemBackground)
            detailViewController.present(sheetNavigation, animated: true)
        }
    }

    private func configureAdaptiveGlassSheet(
        _ sheetNavigation: UINavigationController,
        expandedBackgroundColor: UIColor
    ) {
        sheetNavigation.modalPresentationStyle = .pageSheet
        if #available(iOS 26.0, *) {
            sheetNavigation.view.backgroundColor = .clear
        }
        if let sheet = sheetNavigation.sheetPresentationController {
            let mediumDetent = UISheetPresentationController.Detent.medium()
            let largeDetent = UISheetPresentationController.Detent.large()
            if #available(iOS 26.1, *) {
                mediumDetent.backgroundEffect = nil
                largeDetent.backgroundEffect = UIColorEffect(color: expandedBackgroundColor)
            }
            sheet.detents = [mediumDetent, largeDetent]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
        }
    }

    private static func makeFavoriteButtonState(for entry: FavoriteEntry?) -> SubjectFavoriteButtonState {
        guard let entry else { return .notFavorited }
        let title: String
        if let rating = entry.rating {
            title = "\(entry.status.displayName) · \(rating)分"
        } else {
            title = entry.status.displayName
        }

        let accent: SubjectFavoriteAccent
        switch entry.status {
        case .wish: accent = .pink
        case .doing: accent = .blue
        case .collect: accent = .green
        case .onHold: accent = .orange
        case .dropped: accent = .gray
        }

        return SubjectFavoriteButtonState(
            title: title,
            isFavorited: true,
            symbolName: entry.status.symbolName,
            accent: accent
        )
    }

    private static func makeFavoriteMetadata(
        detail: SubjectDetail?,
        preview: SubjectDetailPreview?
    ) -> FavoriteSubjectMetadata? {
        if let detail {
            return FavoriteSubjectMetadata(
                title: detail.displayTitle,
                coverURL: detail.preferredCoverURL,
                airDate: detail.date,
                ratingScore: detail.rating.score,
                ratingTotal: detail.rating.total
            )
        }
        if let preview,
           let title = preview.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            return FavoriteSubjectMetadata(
                title: title,
                coverURL: preview.coverURL,
                airDate: preview.airDate,
                ratingScore: preview.ratingScore,
                ratingTotal: preview.ratingTotal
            )
        }
        return nil
    }

    private nonisolated static func resolveDownloadStream(
        packageName: String,
        playPageURL: URL,
        store: SourceModuleStore,
        preferredSession: SourceParserSession?,
        preferredPackage: String?
    ) async throws -> DownloadStreamResolution {
        let session: SourceParserSession
        if let preferredSession, preferredPackage == packageName {
            session = preferredSession
        } else {
            session = try await store.makeSession(forPackageName: packageName)
        }
        let outcome = try await session.resolveVideo(playPageURL: playPageURL)
        switch outcome {
        case .stream(let stream):
            var headers = stream.headers
            if !headers.keys.contains(where: { $0.caseInsensitiveCompare("User-Agent") == .orderedSame }) {
                headers["User-Agent"] = session.package.manifest.features.video?.userAgent
                    ?? session.package.manifest.userAgent
                    ?? BgmSourceParser.defaultUserAgent
            }
            let hasCookieHeader = headers.keys.contains {
                $0.caseInsensitiveCompare("Cookie") == .orderedSame
            }
            let cookieProvider: (@Sendable (URL) -> String?)?
            if hasCookieHeader {
                cookieProvider = nil
            } else {
                let sessionStore = session.store
                cookieProvider = { url in sessionStore.cookieHeader(for: url) }
            }
            return .stream(
                DownloadResolvedStream(
                    url: stream.url,
                    headers: headers,
                    cookieProvider: cookieProvider
                )
            )
        case .openInBrowser:
            return .requiresWebView
        case .requiresCookieVerification:
            return .requiresCookieVerification
        }
    }

    private func makeDownloadStreamResolver(
        preferredSession: SourceParserSession? = nil
    ) -> DownloadStreamResolver {
        let store = sourceModuleStore
        let preferredPackage = preferredSession?.package.manifest.packageName
        return { packageName, playPageURL in
            try await Self.resolveDownloadStream(
                packageName: packageName,
                playPageURL: playPageURL,
                store: store,
                preferredSession: preferredSession,
                preferredPackage: preferredPackage
            )
        }
    }

    private func makeDownloadListViewController() -> DownloadListViewController {
        weak var listViewControllerRef: DownloadListViewController?
        let listViewController = DownloadListViewController(
            manager: downloadManager,
            onPlayVideo: { task, fileURL in
                guard let navigation = listViewControllerRef?.navigationController else { return }
                guard FileManager.default.fileExists(atPath: fileURL.path) else {
                    let alert = UIAlertController(
                        title: "无法播放",
                        message: "本地视频文件不存在。",
                        preferredStyle: .alert
                    )
                    alert.addAction(UIAlertAction(title: "好", style: .default))
                    listViewControllerRef?.present(alert, animated: true)
                    return
                }
                let fileSizeBytes: Int64?
                if case .completed(_, let size, _) = task.state {
                    fileSizeBytes = size
                } else {
                    fileSizeBytes = nil
                }
                let offlinePlayer = SourceOfflinePlayerViewController(
                    fileURL: fileURL,
                    seriesTitle: task.seriesTitle,
                    episodeTitle: task.episodeTitle,
                    sourceInfo: task.sourceSubtitle,
                    fileSizeBytes: fileSizeBytes
                )
                navigation.pushViewController(offlinePlayer, animated: true)
            }
        )
        listViewControllerRef = listViewController
        return listViewController
    }

    private func presentDownloadSelectionSheet(
        from playbackViewController: UIViewController,
        context: SourcePlaybackDownloadContext
    ) {
        guard playbackViewController.presentedViewController == nil else { return }
        let packageName = context.session.package.manifest.packageName
        let sourceName = context.session.package.manifest.name
        let lines = context.lines.map { line in
            DownloadCatalogLine(
                title: line.title,
                episodes: line.episodes.map { episode in
                    DownloadCatalogEpisode(title: episode.title, playPageURL: episode.playPageURL)
                }
            )
        }
        let initialSelectedEpisode = context.activeEpisode.map {
            (lineIndex: $0.section, episodeIndex: $0.row)
        }

        weak var sheetNavigationRef: UINavigationController?
        let sheetVC = DownloadSelectionSheetViewController(
            seriesTitle: context.item.title,
            lines: lines,
            initialLineIndex: context.currentLineIndex,
            initialSelectedEpisode: initialSelectedEpisode,
            existingStatusProvider: { [weak self] playPageURL in
                self?.downloadManager.existingStatus(
                    sourcePackageName: packageName,
                    playPageURL: playPageURL
                )
            },
            onConfirmDownload: { [weak self, weak playbackViewController] selectedLine, selectedEpisodes in
                guard let self else { return }
                let resolver = self.makeDownloadStreamResolver(preferredSession: context.session)
                self.downloadManager.enqueueBatch(
                    seriesTitle: context.item.title,
                    sourcePackageName: packageName,
                    sourceName: sourceName,
                    lineTitle: selectedLine.title,
                    episodes: selectedEpisodes,
                    preferredResolver: resolver
                )
                let pushDownloads: () -> Void = { [weak self, weak playbackViewController] in
                    guard let self, let playbackViewController else { return }
                    (playbackViewController as? SourcePlaybackViewController)?.pausePlayback()
                    playbackViewController.navigationController?.pushViewController(
                        self.makeDownloadListViewController(),
                        animated: true
                    )
                }
                if let sheetNavigation = sheetNavigationRef {
                    sheetNavigation.dismiss(animated: true, completion: pushDownloads)
                } else {
                    pushDownloads()
                }
            }
        )

        let sheetNavigation = UINavigationController(rootViewController: sheetVC)
        sheetNavigation.modalPresentationStyle = .pageSheet
        sheetNavigation.overrideUserInterfaceStyle = .dark
        sheetNavigation.view.backgroundColor = .systemGroupedBackground
        if let sheet = sheetNavigation.sheetPresentationController {
            if #available(iOS 17.0, *) {
                sheet.traitOverrides.userInterfaceStyle = .dark
            } else {
                sheet.overrideTraitCollection = UITraitCollection(userInterfaceStyle: .dark)
            }
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            if #available(iOS 26.1, *) {
                sheet.backgroundEffect = UIColorEffect(color: .systemGroupedBackground)
            }
        }
        sheetNavigationRef = sheetNavigation
        playbackViewController.present(sheetNavigation, animated: true)
    }

    private func makeTab(
        rootViewController: UIViewController,
        title: String,
        icon: String
    ) -> UINavigationController {
        let navigation = AdaptiveNavigationController(rootViewController: rootViewController)
        navigation.tabBarItem = UITabBarItem(
            title: title,
            image: UIImage(systemName: icon),
            selectedImage: UIImage(systemName: icon)
        )
        return navigation
    }
}

/// Ensures the status bar follows the active screen, hides the shared navigation bar for
/// playback screens that own an isolated dark bar, and keeps non-detail screens using the
/// default navigation bar tint after popping from a dark `SubjectDetailViewController`.
private final class AdaptiveNavigationController: UINavigationController, UINavigationControllerDelegate, UIGestureRecognizerDelegate {
    override var childForStatusBarStyle: UIViewController? {
        nil
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        if let top = topViewController {
            let preferred = top.preferredStatusBarStyle
            if preferred != .default {
                return preferred
            }
        }
        let style = view.window?.traitCollection.userInterfaceStyle ?? traitCollection.userInterfaceStyle
        return style == .dark ? .lightContent : .darkContent
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === interactivePopGestureRecognizer else { return true }
        return viewControllers.count > 1 && transitionCoordinator == nil
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) else {
            return
        }
        setNeedsStatusBarAppearanceUpdate()
        tabBarController?.setNeedsStatusBarAppearanceUpdate()
    }

    override init(rootViewController: UIViewController) {
        super.init(rootViewController: rootViewController)
        delegate = self
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func usesIsolatedNavigationBar(_ viewController: UIViewController?) -> Bool {
        viewController is SourcePlaybackViewController || viewController is SourceOfflinePlayerViewController
    }

    func navigationController(
        _ navigationController: UINavigationController,
        willShow viewController: UIViewController,
        animated: Bool
    ) {
        let hidesSharedBar = usesIsolatedNavigationBar(viewController)
        if navigationController.isNavigationBarHidden != hidesSharedBar {
            navigationController.setNavigationBarHidden(hidesSharedBar, animated: animated)
        }
        let shouldResetTint = !(viewController is SubjectDetailViewController)
        if let coordinator = transitionCoordinator {
            coordinator.animate(alongsideTransition: { [weak self] context in
                guard !context.isInteractive else { return }
                if shouldResetTint {
                    self?.navigationBar.tintColor = nil
                }
                self?.setNeedsStatusBarAppearanceUpdate()
                self?.tabBarController?.setNeedsStatusBarAppearanceUpdate()
            }, completion: { [weak self] context in
                guard let self else { return }
                if context.isCancelled {
                    let currentHidesBar = self.usesIsolatedNavigationBar(self.topViewController)
                    if self.isNavigationBarHidden != currentHidesBar {
                        self.setNavigationBarHidden(currentHidesBar, animated: false)
                    }
                    self.setNeedsStatusBarAppearanceUpdate()
                    self.tabBarController?.setNeedsStatusBarAppearanceUpdate()
                    return
                }
                if shouldResetTint {
                    self.navigationBar.tintColor = nil
                }
                self.setNeedsStatusBarAppearanceUpdate()
                self.tabBarController?.setNeedsStatusBarAppearanceUpdate()
            })
        } else {
            if shouldResetTint {
                navigationBar.tintColor = nil
            }
            setNeedsStatusBarAppearanceUpdate()
            tabBarController?.setNeedsStatusBarAppearanceUpdate()
        }
    }

    func navigationController(
        _ navigationController: UINavigationController,
        didShow viewController: UIViewController,
        animated: Bool
    ) {
        let hidesSharedBar = usesIsolatedNavigationBar(viewController)
        if navigationController.isNavigationBarHidden != hidesSharedBar {
            navigationController.setNavigationBarHidden(hidesSharedBar, animated: false)
        }
        if !(viewController is SubjectDetailViewController) {
            navigationBar.tintColor = nil
        }
        setNeedsStatusBarAppearanceUpdate()
        tabBarController?.setNeedsStatusBarAppearanceUpdate()
    }
}
