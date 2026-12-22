// BgmSettings
// Lists the app's own license and the licenses of the third-party projects it uses.

#if canImport(UIKit)
import UIKit

final class OpenSourceLicensesViewController: UITableViewController {
    private struct LicenseEntry {
        let name: String
        let license: String
        /// Version pinned by the component the app ships, when the license applies to a versioned build.
        let version: String?
        /// Name of the bundled license text resource, without the `.txt` extension.
        let resourceName: String

        init(name: String, license: String, version: String? = nil, resourceName: String) {
            self.name = name
            self.license = license
            self.version = version
            self.resourceName = resourceName
        }

        var title: String {
            guard let version else { return name }
            return "\(name) \(version)"
        }
    }

    private struct LicenseSection {
        let title: String
        let entries: [LicenseEntry]
    }

    private let sections: [LicenseSection] = [
        LicenseSection(title: "本项目", entries: [
            LicenseEntry(
                name: "番剧下载",
                license: "GNU General Public License v3.0（GPLv3）",
                resourceName: "GPLv3"
            ),
        ]),
        LicenseSection(title: "第三方开源项目", entries: [
            LicenseEntry(
                name: "FSPlayer",
                license: "GNU Lesser General Public License v2.1 或更高版本（LGPL-2.1-or-later）",
                version: "1.1.5-beta-5",
                resourceName: "LGPLv2.1"
            ),
            LicenseEntry(
                name: "SwiftSoup",
                license: "MIT License",
                version: "2.15.0",
                resourceName: "SwiftSoup-MIT"
            ),
            LicenseEntry(
                name: "ZIPFoundation",
                license: "MIT License",
                version: "0.9.19",
                resourceName: "ZIPFoundation-MIT"
            ),
        ]),
        LicenseSection(title: "FSPlayer 静态链接的组件", entries: [
            LicenseEntry(
                name: "FFmpeg",
                license: "GNU Lesser General Public License v2.1 或更高版本（LGPL-2.1-or-later）",
                version: "8.1.2",
                resourceName: "FFmpeg-LGPLv2.1"
            ),
            LicenseEntry(
                name: "OpenSSL",
                license: "Apache License 2.0",
                version: "3.5.9",
                resourceName: "OpenSSL-Apache2"
            ),
            LicenseEntry(
                name: "libopus",
                license: "BSD 3-Clause License",
                version: "1.6.1",
                resourceName: "libopus-BSD"
            ),
            LicenseEntry(
                name: "dav1d",
                license: "BSD 2-Clause License",
                version: "1.5.4",
                resourceName: "dav1d-BSD"
            ),
            LicenseEntry(
                name: "libsmb2",
                license: "GNU Lesser General Public License v2.1 或更高版本（LGPL-2.1-or-later）",
                version: "6.2",
                resourceName: "libsmb2-LGPLv2.1"
            ),
            LicenseEntry(
                name: "libbluray",
                license: "GNU Lesser General Public License v2.1（LGPL-2.1）",
                version: "1.5.0",
                resourceName: "libbluray-LGPLv2.1"
            ),
            LicenseEntry(
                name: "libwebp",
                license: "BSD 3-Clause License",
                version: "1.6.0",
                resourceName: "libwebp-BSD"
            ),
            LicenseEntry(
                name: "libxml2",
                license: "MIT License",
                version: "2.15.3",
                resourceName: "libxml2-MIT"
            ),
            LicenseEntry(
                name: "libuavs3d",
                license: "BSD 3-Clause License",
                version: "1.2.1",
                resourceName: "libuavs3d-BSD"
            ),
            LicenseEntry(
                name: "libass",
                license: "ISC License",
                version: "0.17.5",
                resourceName: "libass-ISC"
            ),
            LicenseEntry(
                name: "FreeType",
                license: "FreeType Project License",
                version: "2.14.3",
                resourceName: "FreeType-FTL"
            ),
            LicenseEntry(
                name: "HarfBuzz",
                license: "MIT License",
                version: "14.3.1",
                resourceName: "HarfBuzz-MIT"
            ),
            LicenseEntry(
                name: "FriBidi",
                license: "GNU Lesser General Public License v2.1 或更高版本（LGPL-2.1-or-later）",
                version: "1.0.16",
                resourceName: "FriBidi-LGPLv2.1"
            ),
        ]),
    ]

    init() {
        super.init(style: .insetGrouped)
        title = "开源许可证"
        navigationItem.backButtonDisplayMode = .minimal
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 64
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard sections.indices.contains(section) else { return 0 }
        return sections[section].entries.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard sections.indices.contains(section) else { return nil }
        return sections[section].title
    }

    override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        guard sections.indices.contains(indexPath.section),
              sections[indexPath.section].entries.indices.contains(indexPath.row) else {
            return UITableViewCell()
        }
        let entry = sections[indexPath.section].entries[indexPath.row]

        let reuseIdentifier = "LicenseCell"
        let cell = tableView.dequeueReusableCell(withIdentifier: reuseIdentifier) ?? {
            UITableViewCell(style: .subtitle, reuseIdentifier: reuseIdentifier)
        }()
        cell.accessoryView = nil
        cell.accessoryType = .disclosureIndicator
        cell.selectionStyle = .default

        var content = cell.defaultContentConfiguration()
        content.text = entry.title
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        content.textProperties.numberOfLines = 0
        content.secondaryText = entry.license
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .subheadline)
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.numberOfLines = 0
        cell.contentConfiguration = content

        cell.isAccessibilityElement = true
        cell.accessibilityLabel = "\(entry.title)，\(entry.license)"
        cell.accessibilityTraits = .button
        cell.accessibilityHint = "查看许可证全文"
        return cell
    }

    override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        indexPath
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard sections.indices.contains(indexPath.section),
              sections[indexPath.section].entries.indices.contains(indexPath.row) else { return }
        let entry = sections[indexPath.section].entries[indexPath.row]
        navigationController?.pushViewController(
            LicenseTextViewController(title: entry.title, resourceName: entry.resourceName),
            animated: true
        )
    }
}

/// Read-only page showing the full text of a single bundled license.
private final class LicenseTextViewController: UIViewController {
    private let resourceName: String
    private let textView = UITextView()

    init(title: String, resourceName: String) {
        self.resourceName = resourceName
        super.init(nibName: nil, bundle: nil)
        self.title = title
        navigationItem.backButtonDisplayMode = .minimal
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.alwaysBounceVertical = true
        textView.backgroundColor = .systemBackground
        textView.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        textView.font = UIFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.adjustsFontForContentSizeCategory = true
        textView.textColor = .label
        textView.accessibilityLabel = "许可证全文"
        view.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            textView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        textView.text = Self.licenseText(resourceName: resourceName)
    }

    /// Reads a bundled license text, falling back to a notice when the resource is missing.
    private static func licenseText(resourceName: String) -> String {
        guard let url = Bundle.module.url(forResource: resourceName, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "未找到许可证全文。"
        }
        return text
    }
}
#endif
