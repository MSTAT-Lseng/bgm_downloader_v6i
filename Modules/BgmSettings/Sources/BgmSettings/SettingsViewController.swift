// BgmSettings
// Basic app information and official website entry.

#if canImport(UIKit)
import UIKit

public final class SettingsViewController: UITableViewController {
    private enum Row: Int, CaseIterable {
        case version
        case updates
        case website

        var title: String {
            switch self {
            case .version: return "应用版本"
            case .updates: return "检查更新"
            case .website: return "官方网站"
            }
        }

        var symbolName: String {
            switch self {
            case .version: return "info.circle"
            case .updates: return "arrow.triangle.2.circlepath"
            case .website: return "globe"
            }
        }
    }

    private let officialWebsiteURL: URL
    private let versionDescription: String

    public init(officialWebsiteURL: URL, bundle: Bundle = .main) {
        self.officialWebsiteURL = officialWebsiteURL

        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        switch (version, build) {
        case let (version?, build?):
            versionDescription = "\(version)（构建 \(build)）"
        case let (version?, nil):
            versionDescription = version
        case let (nil, build?):
            versionDescription = "构建 \(build)"
        case (nil, nil):
            versionDescription = "未知版本"
        }

        super.init(style: .insetGrouped)
        title = "设置"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 64
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        Row.allCases.count
    }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        "关于应用"
    }

    public override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "SettingsCell")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "SettingsCell")
        guard let row = Row(rawValue: indexPath.row) else { return cell }

        var content = cell.defaultContentConfiguration()
        content.text = row.title
        content.image = UIImage(systemName: row.symbolName)
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        content.textProperties.numberOfLines = 0
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .subheadline)
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.numberOfLines = 0
        content.imageProperties.tintColor = .systemBlue

        switch row {
        case .version:
            content.secondaryText = versionDescription
        case .updates:
            // TODO: Connect the update service after its endpoint is defined.
            content.textProperties.color = .secondaryLabel
            content.imageProperties.tintColor = .secondaryLabel
        case .website:
            break
        }

        cell.contentConfiguration = content
        cell.accessoryType = row == .website ? .disclosureIndicator : .none
        cell.selectionStyle = row == .website ? .default : .none
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = row.title
        cell.accessibilityValue = content.secondaryText
        cell.accessibilityTraits = row == .website ? .link : .staticText
        if row == .updates {
            cell.accessibilityTraits.insert(.notEnabled)
        }
        cell.accessibilityHint = row == .website ? "在浏览器中打开官方网站" : nil
        return cell
    }

    public override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        Row(rawValue: indexPath.row) == .website ? indexPath : nil
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard Row(rawValue: indexPath.row) == .website else { return }

        UIApplication.shared.open(officialWebsiteURL, options: [:]) { [weak self] success in
            guard !success, let self,
                  self.viewIfLoaded?.window != nil,
                  self.presentedViewController == nil else { return }
            let alert = UIAlertController(
                title: "无法打开网站",
                message: "请稍后重试。",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "好", style: .default))
            self.present(alert, animated: true)
        }
    }
}
#endif
