// BgmURLRewrite
// Add/edit sheet for a URL rewrite rule.

#if canImport(UIKit)
import UIKit

final class URLRewriteRuleEditorViewController: UITableViewController, UITextFieldDelegate {
    private enum Section: Int, CaseIterable {
        case name
        case originalURL
        case replacementURL
        case version

        var header: String {
            switch self {
            case .name: return "名称"
            case .originalURL: return "原始 URL"
            case .replacementURL: return "替换 URL"
            case .version: return "版本"
            }
        }

        func footer(isBuiltIn: Bool) -> String? {
            switch self {
            case .name:
                return nil
            case .originalURL:
                return isBuiltIn
                    ? "支持正则表达式\n内置规则不可修改名称、原始 URL 和版本"
                    : "支持正则表达式"
            case .replacementURL:
                return "支持 $1 等捕获组引用，留空表示不进行替换"
            case .version:
                return "仅限纯数字"
            }
        }
    }

    private let store: URLRewriteStore
    private let existingRule: URLRewriteRule?
    private let onSaved: () -> Void

    private let nameField = UITextField()
    private let originalURLField = UITextField()
    private let replacementURLField = UITextField()
    private let versionField = UITextField()

    private var isBuiltIn: Bool {
        existingRule?.isBuiltIn == true
    }

    init(
        store: URLRewriteStore,
        rule: URLRewriteRule?,
        onSaved: @escaping () -> Void
    ) {
        self.store = store
        self.existingRule = rule
        self.onSaved = onSaved
        super.init(style: .insetGrouped)
        title = rule == nil ? "新增规则" : "编辑规则"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        tableView.allowsSelection = false

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "取消",
            style: .plain,
            target: self,
            action: #selector(handleCancel)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "保存",
            style: .done,
            target: self,
            action: #selector(handleSave)
        )

        configureField(nameField, keyboard: .default, locked: isBuiltIn)
        configureField(originalURLField, keyboard: .URL, locked: isBuiltIn)
        configureField(replacementURLField, keyboard: .URL, locked: false)
        configureField(versionField, keyboard: .numberPad, locked: isBuiltIn)
        versionField.delegate = self

        if let rule = existingRule {
            nameField.text = rule.name
            originalURLField.text = rule.originalURLPattern
            replacementURLField.text = rule.replacementURL
            versionField.text = String(rule.version)
        } else {
            versionField.text = "1"
        }
    }

    private func configureField(
        _ field: UITextField,
        keyboard: UIKeyboardType,
        locked: Bool
    ) {
        field.keyboardType = keyboard
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.clearButtonMode = locked ? .never : .whileEditing
        field.isEnabled = !locked
        field.textColor = locked ? .secondaryLabel : .label
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.translatesAutoresizingMaskIntoConstraints = false
    }

    private func field(for section: Section) -> UITextField {
        switch section {
        case .name: return nameField
        case .originalURL: return originalURLField
        case .replacementURL: return replacementURLField
        case .version: return versionField
        }
    }

    // MARK: - Actions

    @objc private func handleCancel() {
        dismiss(animated: true)
    }

    @objc private func handleSave() {
        let nameText = nameField.text ?? ""
        let originalText = originalURLField.text ?? ""
        let replacementText = replacementURLField.text ?? ""
        let versionText = (versionField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let digitsOnly = !versionText.isEmpty && versionText.unicodeScalars.allSatisfy {
            ("0"..."9").contains($0)
        }
        guard digitsOnly, let version = Int(versionText) else {
            presentAlert(title: "保存失败", message: "版本必须为纯数字")
            return
        }

        do {
            if let existingRule {
                try store.updateRule(
                    id: existingRule.id,
                    name: nameText,
                    originalURLPattern: originalText,
                    replacementURL: replacementText,
                    version: version
                )
            } else {
                try store.addRule(
                    name: nameText,
                    originalURLPattern: originalText,
                    replacementURL: replacementText,
                    version: version
                )
            }
            onSaved()
            dismiss(animated: true)
        } catch {
            presentAlert(title: "保存失败", message: error.localizedDescription)
        }
    }

    private func presentAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }

    // MARK: - UITextFieldDelegate

    func textField(
        _ textField: UITextField,
        shouldChangeCharactersIn range: NSRange,
        replacementString string: String
    ) -> Bool {
        guard textField === versionField else { return true }
        return string.unicodeScalars.allSatisfy { ("0"..."9").contains($0) }
    }

    // MARK: - UITableViewDataSource

    override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        1
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        Section(rawValue: section)?.header
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        Section(rawValue: section)?.footer(isBuiltIn: isBuiltIn)
    }

    override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        guard let section = Section(rawValue: indexPath.section) else { return cell }

        let textField = field(for: section)
        textField.removeFromSuperview()
        cell.contentView.addSubview(textField)
        let margins = cell.contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            textField.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            textField.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            textField.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 11),
            textField.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -11),
        ])
        return cell
    }
}
#endif
