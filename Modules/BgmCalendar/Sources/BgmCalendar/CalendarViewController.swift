// BgmCalendar
// Main view controller for the calendar tab, displaying weekly broadcast cards
// ordered starting from the current system weekday.

#if canImport(UIKit)
import UIKit

/// Entry view controller for the Bangumi calendar tab.
public final class CalendarViewController: UIViewController {
    private static let columnCount: CGFloat = 3
    private static let horizontalInset: CGFloat = 12
    private static let interItemSpacing: CGFloat = 8
    private static let lineSpacing: CGFloat = 10
    private static let headerHeight: CGFloat = 44

    private let client: CalendarClient
    private let imageLoader: CalendarImageLoader
    private let calendar: Calendar
    private let dateProvider: () -> Date
    private let onSelectSubject: ((CalendarSubject) -> Void)?

    private var days: [CalendarDay] = []
    private var loadTask: Task<Void, Never>?
    private var prefetchTasks: [IndexPath: Task<Void, Never>] = [:]
    private var lastLayoutWidth: CGFloat = 0
    private var coverTargetSize: CGSize = .zero

    private let flowLayout: UICollectionViewFlowLayout = {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.sectionInsetReference = .fromSafeArea
        layout.minimumInteritemSpacing = CalendarViewController.interItemSpacing
        layout.minimumLineSpacing = CalendarViewController.lineSpacing
        layout.sectionInset = UIEdgeInsets(
            top: 8,
            left: CalendarViewController.horizontalInset,
            bottom: 16,
            right: CalendarViewController.horizontalInset
        )
        return layout
    }()

    private lazy var collectionView: UICollectionView = {
        let view = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
        view.backgroundColor = .systemBackground
        view.alwaysBounceVertical = true
        view.dataSource = self
        view.prefetchDataSource = self
        view.delegate = self
        view.register(
            CalendarSubjectCell.self,
            forCellWithReuseIdentifier: CalendarSubjectCell.reuseIdentifier
        )
        view.register(
            CalendarWeekdayHeaderView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: CalendarWeekdayHeaderView.reuseIdentifier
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

    private let emptyLabel: UILabel = {
        let label = UILabel()
        label.text = "暂无放送数据"
        label.font = .systemFont(ofSize: 15)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.isHidden = true
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private let errorLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 15)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    private lazy var retryButton: UIButton = {
        var config = UIButton.Configuration.filled()
        config.title = "重试"
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20)
        let button = UIButton(configuration: config)
        button.addTarget(self, action: #selector(handleRetryTapped), for: .touchUpInside)
        return button
    }()

    private lazy var errorStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [errorLabel, retryButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.isHidden = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    public init(
        client: CalendarClient = CalendarClient(),
        calendar: Calendar = .current,
        dateProvider: @escaping () -> Date = Date.init,
        onSelectSubject: ((CalendarSubject) -> Void)? = nil
    ) {
        self.client = client
        self.imageLoader = .shared
        self.calendar = calendar
        self.dateProvider = dateProvider
        self.onSelectSubject = onSelectSubject
        super.init(nibName: nil, bundle: nil)
        self.title = "日历"
        self.navigationItem.backButtonDisplayMode = .minimal
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        loadTask?.cancel()
        prefetchTasks.values.forEach { $0.cancel() }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        setupViews()
        loadCalendar(isUserRefresh: false)
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateLayoutSizesIfNeeded()
    }

    private func setupViews() {
        refreshControl.addTarget(self, action: #selector(handlePullToRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        view.addSubview(collectionView)
        view.addSubview(activityIndicator)
        view.addSubview(emptyLabel)
        view.addSubview(errorStackView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            activityIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),

            errorStackView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            errorStackView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            errorStackView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            errorStackView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
    }

    private func updateLayoutSizesIfNeeded() {
        let safeWidth = collectionView.safeAreaLayoutGuide.layoutFrame.width
        let width = safeWidth > 0 ? safeWidth : collectionView.bounds.width
        guard width > 0, width != lastLayoutWidth else { return }
        lastLayoutWidth = width

        let totalHorizontalPadding = Self.horizontalInset * 2
            + Self.interItemSpacing * (Self.columnCount - 1)
        let itemWidth = floor((width - totalHorizontalPadding) / Self.columnCount)
        let itemHeight = CalendarSubjectCell.cardHeight(forWidth: itemWidth)
        coverTargetSize = CGSize(
            width: itemWidth,
            height: ceil(itemWidth * CalendarSubjectCell.coverAspectRatio)
        )

        flowLayout.itemSize = CGSize(width: itemWidth, height: itemHeight)
        flowLayout.headerReferenceSize = CGSize(width: width, height: Self.headerHeight)
        flowLayout.invalidateLayout()
    }

    private var currentDisplayScale: CGFloat {
        let scale = traitCollection.displayScale
        return scale > 0 ? scale : UIScreen.main.scale
    }

    private func cancelAllPrefetches() {
        prefetchTasks.values.forEach { $0.cancel() }
        prefetchTasks.removeAll()
    }

    @objc
    private func handlePullToRefresh() {
        loadCalendar(isUserRefresh: true)
    }

    @objc
    private func handleRetryTapped() {
        loadCalendar(isUserRefresh: false)
    }

    private func loadCalendar(isUserRefresh: Bool) {
        BgmCalendar.logger.v("Loading calendar (isUserRefresh=\(isUserRefresh))")
        loadTask?.cancel()

        if !isUserRefresh && days.isEmpty {
            activityIndicator.startAnimating()
        }
        errorStackView.isHidden = true
        emptyLabel.isHidden = true

        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let fetched = try await self.client.fetchCalendar()
                guard !Task.isCancelled else { return }

                let ordered = CalendarOrdering.orderedDays(
                    fetched,
                    startingFrom: self.dateProvider(),
                    calendar: self.calendar
                )
                self.cancelAllPrefetches()
                self.days = ordered
                self.collectionView.reloadData()
                self.activityIndicator.stopAnimating()
                self.refreshControl.endRefreshing()
                self.emptyLabel.isHidden = !ordered.isEmpty
                self.errorStackView.isHidden = true
            } catch {
                guard !Task.isCancelled else { return }
                BgmCalendar.logger.e("CalendarViewController failed to load calendar", error: error)

                self.activityIndicator.stopAnimating()
                self.refreshControl.endRefreshing()
                if self.days.isEmpty {
                    let message = error.localizedDescription
                    self.errorLabel.text = message.isEmpty ? "加载失败，请稍后重试" : message
                    self.errorStackView.isHidden = false
                }
            }
        }
    }
}

extension CalendarViewController: UICollectionViewDataSource {
    public func numberOfSections(in collectionView: UICollectionView) -> Int {
        days.count
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        numberOfItemsInSection section: Int
    ) -> Int {
        days[section].items.count
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: CalendarSubjectCell.reuseIdentifier,
            for: indexPath
        ) as? CalendarSubjectCell else {
            return UICollectionViewCell()
        }
        let subject = days[indexPath.section].items[indexPath.item]
        cell.configure(
            with: subject,
            imageLoader: imageLoader,
            targetSize: coverTargetSize,
            displayScale: currentDisplayScale
        )
        return cell
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        guard kind == UICollectionView.elementKindSectionHeader,
              let header = collectionView.dequeueReusableSupplementaryView(
                  ofKind: kind,
                  withReuseIdentifier: CalendarWeekdayHeaderView.reuseIdentifier,
                  for: indexPath
              ) as? CalendarWeekdayHeaderView
        else {
            return UICollectionReusableView()
        }
        header.configure(title: days[indexPath.section].weekday.displayTitle)
        return header
    }
}

extension CalendarViewController: UICollectionViewDataSourcePrefetching {
    public func collectionView(
        _ collectionView: UICollectionView,
        prefetchItemsAt indexPaths: [IndexPath]
    ) {
        let targetSize = coverTargetSize
        let scale = currentDisplayScale

        for indexPath in indexPaths {
            guard prefetchTasks[indexPath] == nil,
                  indexPath.section < days.count,
                  indexPath.item < days[indexPath.section].items.count,
                  let url = days[indexPath.section].items[indexPath.item].preferredCoverURL
            else {
                continue
            }

            if imageLoader.cachedImage(for: url, targetSize: targetSize, scale: scale) != nil {
                continue
            }

            prefetchTasks[indexPath] = Task { @MainActor [weak self] in
                guard let self else { return }
                _ = await self.imageLoader.loadImage(
                    from: url,
                    targetSize: targetSize,
                    scale: scale,
                    priority: .utility
                )
                guard !Task.isCancelled else { return }
                self.prefetchTasks.removeValue(forKey: indexPath)
            }
        }
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        cancelPrefetchingForItemsAt indexPaths: [IndexPath]
    ) {
        for indexPath in indexPaths {
            prefetchTasks.removeValue(forKey: indexPath)?.cancel()
        }
    }
}

extension CalendarViewController: UICollectionViewDelegate {
    public func collectionView(
        _ collectionView: UICollectionView,
        didSelectItemAt indexPath: IndexPath
    ) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard indexPath.section < days.count,
              indexPath.item < days[indexPath.section].items.count
        else {
            return
        }
        onSelectSubject?(days[indexPath.section].items[indexPath.item])
    }
}
#endif
