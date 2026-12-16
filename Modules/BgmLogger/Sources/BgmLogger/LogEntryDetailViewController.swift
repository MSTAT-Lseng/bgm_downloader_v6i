// BgmLogger
// Detail screen showing complete metadata and full selectable text for a single log entry.

#if canImport(UIKit)
import UIKit

/// Displays the full metadata and message body of a single `LogEntry` with copy and share actions.
public final class LogEntryDetailViewController: UITableViewController {
    private enum Section: Int, CaseIterable {
        case metadata
        case message
    }

    private enum MetadataRow: Int, CaseIterable {
        case level
        case module
        case timestamp
        case location
        case function

        var title: String {
            switch self {
            case .level: return "日志级别"
            case .module: return "所属模块"
            case .timestamp: return "记录时间"
            case .location: return "文件位置"
            case .function: return "调用函数"
            }
        }
    }

    private let entry: LogEntry

    private lazy var copyBarButtonItem: UIBarButtonItem = {
        let item = UIBarButtonItem(
            image: UIImage(systemName: "doc.on.doc"),
            style: .plain,
            target: self,
            action: #selector(handleCopyTapped)
        )
        item.accessibilityLabel = "复制日志"
        return item
    }()

    private lazy var shareBarButtonItem: UIBarButtonItem = {
        let item = UIBarButtonItem(
            image: UIImage(systemName: "square.and.arrow.up"),
            style: .plain,
            target: self,
            action: #selector(handleShareTapped)
        )
        item.accessibilityLabel = "分享日志"
        return item
    }()

    public init(entry: LogEntry) {
        self.entry = entry
        super.init(style: .insetGrouped)
        self.title = "日志详情"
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
        tableView.estimatedRowHeight = 52
        navigationItem.rightBarButtonItems = [shareBarButtonItem, copyBarButtonItem]
    }

    // MARK: - UITableViewDataSource

    public override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let kind = Section(rawValue: section) else { return 0 }
        switch kind {
        case .metadata: return MetadataRow.allCases.count
        case .message: return 1
        }
    }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard let kind = Section(rawValue: section) else { return nil }
        switch kind {
        case .metadata: return "基本信息"
        case .message: return "日志内容（可长按选择）"
        }
    }

    public override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        guard let kind = Section(rawValue: indexPath.section) else {
            return UITableViewCell()
        }

        switch kind {
        case .metadata:
            return makeMetadataCell(for: MetadataRow(rawValue: indexPath.row) ?? .level)
        case .message:
            return makeMessageCell()
        }
    }

    private func makeMetadataCell(for row: MetadataRow) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.selectionStyle = .none
        var content = cell.defaultContentConfiguration()
        content.text = row.title
        content.textProperties.font = .preferredFont(forTextStyle: .footnote)
        content.textProperties.color = .secondaryLabel
        content.secondaryTextProperties.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        content.secondaryTextProperties.color = .label
        content.secondaryTextProperties.numberOfLines = 0

        switch row {
        case .level:
            content.secondaryText = entry.level.displayName
            content.secondaryTextProperties.color = entry.level.badgeColor
            content.secondaryTextProperties.font = .systemFont(ofSize: 15, weight: .semibold)
        case .module:
            content.secondaryText = entry.module
        case .timestamp:
            content.secondaryText = entry.formattedTimestamp
        case .location:
            content.secondaryText = entry.location
        case .function:
            content.secondaryText = entry.function
        }

        cell.contentConfiguration = content
        return cell
    }

    private func makeMessageCell() -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.selectionStyle = .none

        let textView = UITextView()
        textView.text = entry.message
        textView.font = .monospacedSystemFont(ofSize: 13.5, weight: .regular)
        textView.textColor = .label
        textView.backgroundColor = .clear
        textView.isEditable = false
        textView.isSelectable = true
        textView.isScrollEnabled = false
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        textView.textContainer.lineFragmentPadding = 0
        textView.translatesAutoresizingMaskIntoConstraints = false

        cell.contentView.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
            textView.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor),
            textView.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor),
        ])
        return cell
    }

    // MARK: - Actions

    @objc private func handleCopyTapped() {
        UIPasteboard.general.string = entry.formattedDetail
        let alert = UIAlertController(title: "已复制到剪贴板", message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }

    @objc private func handleShareTapped() {
        let activityController = UIActivityViewController(
            activityItems: [entry.formattedDetail],
            applicationActivities: nil
        )
        if let popover = activityController.popoverPresentationController {
            popover.barButtonItem = shareBarButtonItem
        }
        present(activityController, animated: true)
    }
}
#endif
