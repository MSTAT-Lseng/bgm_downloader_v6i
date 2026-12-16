// BgmSettings
// Basic app information, official website entry, and log viewer entry.

#if canImport(UIKit)
import BgmLogger
import UIKit

public final class SettingsViewController: UITableViewController {
    private enum Section: Int, CaseIterable {
        case about
        case diagnostics

        var title: String {
            switch self {
            case .about: return "关于应用"
            case .diagnostics: return "诊断"
            }
        }
    }

    private enum AboutRow: Int, CaseIterable {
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

    private enum DiagnosticsRow: Int, CaseIterable {
        case logs

        var title: String {
            switch self {
            case .logs: return "运行日志"
            }
        }

        var subtitle: String {
            switch self {
            case .logs: return "查看、筛选与导出应用日志"
            }
        }

        var symbolName: String {
            switch self {
            case .logs: return "doc.text.magnifyingglass"
            }
        }
    }

    private static let logger = BgmLogger.module("BgmSettings")

    private let officialWebsiteURL: URL
    private let versionDescription: String
    private let logStore: LogFileStore

    public init(
        officialWebsiteURL: URL,
        bundle: Bundle = .main,
        logStore: LogFileStore = .shared
    ) {
        self.officialWebsiteURL = officialWebsiteURL
        self.logStore = logStore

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
        navigationItem.backButtonDisplayMode = .minimal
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
        Self.logger.v("SettingsViewController loaded (version=\(versionDescription))")
    }

    public override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let kind = Section(rawValue: section) else { return 0 }
        switch kind {
        case .about: return AboutRow.allCases.count
        case .diagnostics: return DiagnosticsRow.allCases.count
        }
    }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        Section(rawValue: section)?.title
    }

    public override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "SettingsCell")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "SettingsCell")
        guard let section = Section(rawValue: indexPath.section) else { return cell }

        var content = cell.defaultContentConfiguration()
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        content.textProperties.numberOfLines = 0
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .subheadline)
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.numberOfLines = 0
        content.imageProperties.tintColor = .systemBlue

        switch section {
        case .about:
            guard let row = AboutRow(rawValue: indexPath.row) else { return cell }
            content.text = row.title
            content.image = UIImage(systemName: row.symbolName)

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

        case .diagnostics:
            guard let row = DiagnosticsRow(rawValue: indexPath.row) else { return cell }
            content.text = row.title
            content.secondaryText = row.subtitle
            content.image = UIImage(systemName: row.symbolName)

            cell.contentConfiguration = content
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = row.title
            cell.accessibilityValue = row.subtitle
            cell.accessibilityTraits = .button
            cell.accessibilityHint = "打开应用运行日志查看器"
        }

        return cell
    }

    public override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        guard let section = Section(rawValue: indexPath.section) else { return nil }
        switch section {
        case .about:
            return AboutRow(rawValue: indexPath.row) == .website ? indexPath : nil
        case .diagnostics:
            return DiagnosticsRow(rawValue: indexPath.row) == .logs ? indexPath : nil
        }
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let section = Section(rawValue: indexPath.section) else { return }

        switch section {
        case .about:
            guard AboutRow(rawValue: indexPath.row) == .website else { return }
            Self.logger.i("Opening official website: \(officialWebsiteURL.absoluteString)")
            UIApplication.shared.open(officialWebsiteURL, options: [:]) { [weak self] success in
                if !success {
                    Self.logger.e("Failed to open official website: \(self?.officialWebsiteURL.absoluteString ?? "")")
                }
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

        case .diagnostics:
            guard DiagnosticsRow(rawValue: indexPath.row) == .logs else { return }
            Self.logger.i("Opening log viewer from Settings")
            let logViewer = LogViewerViewController(store: logStore)
            navigationController?.pushViewController(logViewer, animated: true)
        }
    }
}
#endif
