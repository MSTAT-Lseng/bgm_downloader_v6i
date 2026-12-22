// BgmURLRewrite
// Management list screen for URL rewrite rules.

#if canImport(UIKit)
import UIKit

public final class URLRewriteListViewController: UITableViewController {
    private static let cellReuseIdentifier = "URLRewriteRuleCell"

    private let store: URLRewriteStore
    private var rules: [URLRewriteRule] = []
    private var changeObserver: NSObjectProtocol?

    public init(store: URLRewriteStore = .shared) {
        self.store = store
        super.init(style: .insetGrouped)
        title = "URL 重写"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let changeObserver {
            NotificationCenter.default.removeObserver(changeObserver)
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 60
        tableView.dragInteractionEnabled = true
        tableView.dragDelegate = self
        tableView.dropDelegate = self

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .add,
            target: self,
            action: #selector(handleAddTapped)
        )

        changeObserver = NotificationCenter.default.addObserver(
            forName: URLRewriteStore.didChangeNotification,
            object: store,
            queue: .main
        ) { [weak self] _ in
            self?.reloadRules()
        }

        reloadRules()
    }

    private func reloadRules() {
        rules = store.listRules()
        tableView.reloadData()
    }

    @objc private func handleAddTapped() {
        presentEditor(for: nil)
    }

    private func presentEditor(for rule: URLRewriteRule?) {
        let editor = URLRewriteRuleEditorViewController(
            store: store,
            rule: rule,
            onSaved: { [weak self] in
                self?.reloadRules()
            }
        )
        let navigation = UINavigationController(rootViewController: editor)
        navigation.modalPresentationStyle = .pageSheet
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.large()]
        }
        present(navigation, animated: true)
    }

    private func presentErrorAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }

    // MARK: - UITableViewDataSource

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rules.count
    }

    public override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.cellReuseIdentifier)
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: Self.cellReuseIdentifier)
        let rule = rules[indexPath.row]

        var content = UIListContentConfiguration.subtitleCell()
        content.text = rule.name
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        content.textProperties.numberOfLines = 0
        content.secondaryText = rule.originalURLPattern
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.numberOfLines = 0
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    public override func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        true
    }

    public override func tableView(
        _ tableView: UITableView,
        moveRowAt sourceIndexPath: IndexPath,
        to destinationIndexPath: IndexPath
    ) {
        guard sourceIndexPath.row != destinationIndexPath.row else { return }
        do {
            try store.moveRule(from: sourceIndexPath.row, to: destinationIndexPath.row)
            rules = store.listRules()
        } catch {
            reloadRules()
            presentErrorAlert(title: "排序失败", message: error.localizedDescription)
        }
    }

    // MARK: - UITableViewDelegate

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard rules.indices.contains(indexPath.row) else { return }
        presentEditor(for: rules[indexPath.row])
    }

    public override func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard rules.indices.contains(indexPath.row) else { return nil }
        let rule = rules[indexPath.row]
        guard !rule.isBuiltIn else { return nil }

        let deleteAction = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, completion in
            guard let self else {
                completion(false)
                return
            }
            do {
                try self.store.deleteRule(id: rule.id)
                if let currentIndex = self.rules.firstIndex(where: { $0.id == rule.id }) {
                    self.rules.remove(at: currentIndex)
                    tableView.deleteRows(at: [IndexPath(row: currentIndex, section: 0)], with: .automatic)
                } else {
                    self.reloadRules()
                }
                completion(true)
            } catch {
                self.presentErrorAlert(title: "删除失败", message: error.localizedDescription)
                completion(false)
            }
        }
        return UISwipeActionsConfiguration(actions: [deleteAction])
    }
}

// MARK: - Drag and drop reordering

extension URLRewriteListViewController: UITableViewDragDelegate, UITableViewDropDelegate {
    public func tableView(
        _ tableView: UITableView,
        itemsForBeginning session: UIDragSession,
        at indexPath: IndexPath
    ) -> [UIDragItem] {
        let item = UIDragItem(itemProvider: NSItemProvider())
        item.localObject = indexPath
        return [item]
    }

    public func tableView(
        _ tableView: UITableView,
        dropSessionDidUpdate session: UIDropSession,
        withDestinationIndexPath destinationIndexPath: IndexPath?
    ) -> UITableViewDropProposal {
        guard session.localDragSession != nil else {
            return UITableViewDropProposal(operation: .cancel)
        }
        return UITableViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
    }

    public func tableView(
        _ tableView: UITableView,
        performDropWith coordinator: UITableViewDropCoordinator
    ) {
        // Reordering is committed in tableView(_:moveRowAt:to:).
    }
}
#endif
