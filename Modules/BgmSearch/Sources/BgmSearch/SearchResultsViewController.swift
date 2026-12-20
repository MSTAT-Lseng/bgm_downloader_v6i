// BgmSearch
// Result list view controller for a Bangumi keyword search.

#if canImport(UIKit)
import UIKit

/// Displays the list of anime subjects matching a keyword, queried from Bangumi.
///
/// The host app handles navigation by supplying `onSelectSubject`.
public final class SearchResultsViewController: UIViewController {
    private let keyword: String
    private let client: SearchClient
    private let imageLoader: SearchImageLoader
    private let onSelectSubject: ((SearchSubject) -> Void)?

    private var results: [SearchSubject] = []
    private var searchTask: Task<Void, Never>?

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

    private func performSearch() {
        searchTask?.cancel()
        messageStackView.isHidden = true
        activityIndicator.startAnimating()

        searchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let page = try await self.client.searchSubjects(keyword: self.keyword)
                guard !Task.isCancelled else { return }

                self.results = page.data
                self.tableView.reloadData()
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
}
#endif
