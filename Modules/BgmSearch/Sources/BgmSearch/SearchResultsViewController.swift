// BgmSearch
// Result list view controller for a Bangumi keyword search.

#if canImport(UIKit)
import UIKit

/// Displays the list of anime subjects matching a keyword, queried from Bangumi.
///
/// The host app handles navigation by supplying `onSelectSubject`.
public final class SearchResultsViewController: UIViewController {
    /// Height of the paging footer shown while more results can still be loaded.
    private static let footerHeight: CGFloat = 56

    private let keyword: String
    private let client: SearchClient
    private let imageLoader: SearchImageLoader
    private let onSelectSubject: ((SearchSubject) -> Void)?

    private var results: [SearchSubject] = []
    private var searchTask: Task<Void, Never>?
    private var loadMoreTask: Task<Void, Never>?
    private var pagingGeneration = 0
    private var hasLoadedAllResults = false
    private var loadMoreFailed = false

    private lazy var tableView: UITableView = {
        let table = UITableView(frame: .zero, style: .plain)
        table.backgroundColor = .systemBackground
        table.dataSource = self
        table.delegate = self
        table.rowHeight = SearchResultCell.rowHeight
        table.estimatedRowHeight = SearchResultCell.rowHeight
        table.separatorInset = UIEdgeInsets(top: 0, left: 100, bottom: 0, right: 0)
        table.tableFooterView = UIView()
        table.register(SearchResultCell.self, forCellReuseIdentifier: SearchResultCell.reuseIdentifier)
        table.translatesAutoresizingMaskIntoConstraints = false
        return table
    }()

    private let activityIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.hidesWhenStopped = true
        indicator.translatesAutoresizingMaskIntoConstraints = false
        return indicator
    }()

    private let footerSpinner: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.hidesWhenStopped = true
        indicator.translatesAutoresizingMaskIntoConstraints = false
        return indicator
    }()

    private lazy var footerRetryButton: UIButton = {
        var config = UIButton.Configuration.gray()
        config.title = "加载失败，点击重试"
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20)
        let button = UIButton(configuration: config)
        button.isHidden = true
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(handleLoadMoreRetryTapped), for: .touchUpInside)
        return button
    }()

    private lazy var footerContainerView: UIView = {
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: Self.footerHeight))
        container.addSubview(footerSpinner)
        container.addSubview(footerRetryButton)
        NSLayoutConstraint.activate([
            footerSpinner.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            footerSpinner.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            footerRetryButton.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            footerRetryButton.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        return container
    }()

    private let messageLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 15)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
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

    private lazy var messageStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [messageLabel, retryButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.isHidden = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    /// - Parameters:
    ///   - keyword: The keyword to search for; surrounding whitespace is trimmed.
    ///   - client: Network client used to query the search endpoint.
    ///   - onSelectSubject: Called when the user taps a result row.
    public init(
        keyword: String,
        client: SearchClient = SearchClient(),
        onSelectSubject: ((SearchSubject) -> Void)? = nil
    ) {
        self.keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        self.client = client
        self.imageLoader = .shared
        self.onSelectSubject = onSelectSubject
        super.init(nibName: nil, bundle: nil)
        self.title = self.keyword
        self.hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        searchTask?.cancel()
        loadMoreTask?.cancel()
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        setupViews()
        performSearch()
    }

    private func setupViews() {
        view.addSubview(tableView)
        view.addSubview(activityIndicator)
        view.addSubview(messageStackView)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            activityIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            messageStackView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            messageStackView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            messageStackView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            messageStackView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
    }

    @objc
    private func handleRetryTapped() {
        performSearch()
    }

    @objc
    private func handleLoadMoreRetryTapped() {
        loadMoreIfNeeded()
    }

    private func performSearch() {
        searchTask?.cancel()
        loadMoreTask?.cancel()
        loadMoreTask = nil
        pagingGeneration += 1
        loadMoreFailed = false
        messageStackView.isHidden = true
        activityIndicator.startAnimating()
        updateFooterState()

        searchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let page = try await self.client.searchSubjects(keyword: self.keyword, offset: 0)
                guard !Task.isCancelled else { return }

                self.results = page.data
                self.hasLoadedAllResults = page.data.count >= page.total
                self.loadMoreFailed = false
                self.tableView.reloadData()
                self.updateFooterState()
                self.activityIndicator.stopAnimating()
                if page.data.isEmpty {
                    self.showMessage("Bangumi 上没有找到“\(self.keyword)”相关的番剧", showsRetry: false)
                } else {
                    self.messageStackView.isHidden = true
                }
            } catch {
                guard !Task.isCancelled else { return }
                BgmSearch.logger.e("Search for \"\(self.keyword)\" failed", error: error)

                self.activityIndicator.stopAnimating()
                let description = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
                self.showMessage(
                    description.isEmpty ? "搜索失败，请稍后重试" : description,
                    showsRetry: true
                )
            }
        }
    }

    private func showMessage(_ text: String, showsRetry: Bool) {
        messageLabel.text = text
        retryButton.isHidden = !showsRetry
        messageStackView.isHidden = false
    }

    // MARK: - Paging

    /// Requests the next page when the list is scrolled close to its bottom.
    private func loadMoreIfNeeded() {
        guard loadMoreTask == nil,
              !results.isEmpty,
              !hasLoadedAllResults
        else {
            return
        }
        loadMoreFailed = false

        let offset = results.count
        pagingGeneration += 1
        let generation = pagingGeneration
        loadMoreTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.pagingGeneration == generation {
                    self.loadMoreTask = nil
                    self.footerSpinner.stopAnimating()
                    self.updateFooterState()
                }
            }
            do {
                let page = try await self.client.searchSubjects(keyword: self.keyword, offset: offset)
                guard !Task.isCancelled, self.pagingGeneration == generation else { return }

                let existingIDs = Set(self.results.map(\.id))
                let appended = page.data.filter { !existingIDs.contains($0.id) }
                guard !appended.isEmpty else {
                    self.hasLoadedAllResults = true
                    return
                }

                let firstNewRow = self.results.count
                self.results.append(contentsOf: appended)
                if self.results.count >= page.total {
                    self.hasLoadedAllResults = true
                }

                let insertedIndexPaths = appended.indices.map {
                    IndexPath(row: firstNewRow + $0, section: 0)
                }
                self.tableView.performBatchUpdates(
                    {
                        self.tableView.insertRows(at: insertedIndexPaths, with: .none)
                    },
                    completion: { _ in
                        self.updateFooterState()
                    }
                )
            } catch {
                guard !Task.isCancelled, self.pagingGeneration == generation else { return }
                BgmSearch.logger.e("Loading more results for \"\(self.keyword)\" failed", error: error)
                self.loadMoreFailed = true
            }
        }
        footerSpinner.startAnimating()
        updateFooterState()
    }

    /// Shows the footer spinner while paging, a retry button after a failed page,
    /// and nothing once every result is loaded.
    private func updateFooterState() {
        let isPaging = loadMoreTask != nil
        let showsRetry = loadMoreFailed && !hasLoadedAllResults && !isPaging
        guard isPaging || showsRetry else {
            footerSpinner.stopAnimating()
            tableView.tableFooterView = UIView()
            return
        }
        footerRetryButton.isHidden = !showsRetry
        if showsRetry {
            footerSpinner.stopAnimating()
        }
        tableView.tableFooterView = footerContainerView
    }

    private var currentDisplayScale: CGFloat {
        let scale = traitCollection.displayScale
        return scale > 0 ? scale : UIScreen.main.scale
    }
}

extension SearchResultsViewController: UITableViewDataSource {
    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        results.count
    }

    public func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: SearchResultCell.reuseIdentifier,
            for: indexPath
        ) as? SearchResultCell else {
            return UITableViewCell()
        }
        cell.configure(
            with: results[indexPath.row],
            imageLoader: imageLoader,
            displayScale: currentDisplayScale
        )
        return cell
    }
}

extension SearchResultsViewController: UITableViewDelegate {
    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.row < results.count else { return }
        onSelectSubject?(results[indexPath.row])
    }

    public func tableView(
        _ tableView: UITableView,
        willDisplay cell: UITableViewCell,
        forRowAt indexPath: IndexPath
    ) {
        guard indexPath.row == results.count - 1 else { return }
        loadMoreIfNeeded()
    }
}
#endif
