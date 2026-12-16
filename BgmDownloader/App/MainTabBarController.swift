import BgmCalendar
import BgmComments
import BgmFavorite
import BgmSettings
import BgmSubjectDetail
import UIKit

/// Root tab bar controller: calendar / favorites / sources / settings.
/// Tabs without an implemented module show a placeholder until ready.
final class MainTabBarController: UITabBarController {
    private let favoriteStore = FavoriteStore()
    private let subjectDetailClient = SubjectDetailClient()
    private weak var favoritesViewController: FavoritesViewController?

    override func viewDidLoad() {
        super.viewDidLoad()
        viewControllers = [
            makeCalendarTab(),
            makeFavoritesTab(),
            makePlaceholderTab(
                title: "源",
                icon: "globe",
                message: "管理搜索数据源，功能待实现。"
            ),
            makeSettingsTab(),
        ]
    }

    private func makeCalendarTab() -> UINavigationController {
        weak var calendarNavigation: UINavigationController?
        let calendarViewController = CalendarViewController { [weak self] subject in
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
            calendarNavigation?.pushViewController(detailViewController, animated: true)
        }
        let navigation = makeTab(
            rootViewController: calendarViewController,
            title: "日历",
            icon: "calendar"
        )
        calendarNavigation = navigation
        return navigation
    }

    private func makeSettingsTab() -> UINavigationController {
        let settingsViewController = SettingsViewController(
            officialWebsiteURL: URL(string: "https://mstat.top/bgm_downloader/")!
        )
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
                favoritesNavigation?.pushViewController(detailViewController, animated: true)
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
            }
        )
        detailViewControllerRef = detailViewController

        let commentsView = CommentsSectionView(subjectID: subjectID)
        commentsView.onOpenUserProfile = { url in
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
            sheetNavigation.modalPresentationStyle = .pageSheet
            if let sheet = sheetNavigation.sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.prefersGrabberVisible = true
            }
            detailViewController.present(sheetNavigation, animated: true)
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

    private func makeTab(
        rootViewController: UIViewController,
        title: String,
        icon: String
    ) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: rootViewController)
        navigation.tabBarItem = UITabBarItem(
            title: title,
            image: UIImage(systemName: icon),
            selectedImage: UIImage(systemName: icon)
        )
        return navigation
    }

    private func makePlaceholderTab(title: String, icon: String, message: String) -> UINavigationController {
        let placeholder = PlaceholderViewController(title: title, message: message)
        return makeTab(rootViewController: placeholder, title: title, icon: icon)
    }
}
