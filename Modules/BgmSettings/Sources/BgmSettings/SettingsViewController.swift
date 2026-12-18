// BgmSettings
// Basic app information, official website entry, and log settings.

#if canImport(UIKit)
import BgmLogger
import UIKit

public final class SettingsViewController: UITableViewController {
    private enum Section: Int, CaseIterable {
        case about
        case logs

        var title: String {
            switch self {
            case .about: return "关于应用"
            case .logs: return "日志"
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

    private enum LogsRow: Int, CaseIterable {
        case viewLogs
        case retention

        var title: String {
            switch self {
            case .viewLogs: return "查看日志"
            case .retention: return "日志保留"
            }
        }

        var symbolName: String {
            switch self {
            case .viewLogs: return "doc.text.magnifyingglass"
            case .retention: return "clock"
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
        tableView.delaysContentTouches = false
        Self.logger.v("SettingsViewController loaded (version=\(versionDescription))")
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tableView.reloadData()
    }

    public override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let kind = Section(rawValue: section) else { return 0 }
        switch kind {
        case .about: return AboutRow.allCases.count
        case .logs: return LogsRow.allCases.count
        }
    }

    public override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        Section(rawValue: section)?.title
    }

    public override func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        if Section(rawValue: indexPath.section) == .logs,
           LogsRow(rawValue: indexPath.row) == .retention {
            let cell = tableView.dequeueReusableCell(withIdentifier: LogRetentionCell.reuseIdentifier)
                as? LogRetentionCell ?? LogRetentionCell()
            cell.configure(hours: logStore.retentionPolicy.maxAgeHours) { [weak self] hours in
                self?.logStore.setRetentionHours(hours)
            }
            return cell
        }
        let isLogRow = Section(rawValue: indexPath.section) == .logs
        let reuseIdentifier = isLogRow ? "LogSettingsCell" : "SettingsCell"
        let cell = tableView.dequeueReusableCell(withIdentifier: reuseIdentifier) ?? {
            let cell = UITableViewCell(style: .subtitle, reuseIdentifier: reuseIdentifier)
            if isLogRow {
                cell.contentView.heightAnchor.constraint(
                    greaterThanOrEqualToConstant: LogRetentionCell.minimumRowHeight
                ).isActive = true
            }
            return cell
        }()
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

        case .logs:
            guard let row = LogsRow(rawValue: indexPath.row) else { return cell }
            cell.contentConfiguration = LogRowContent.configuration(
                title: row.title, symbolName: row.symbolName
            )
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = row.title
            cell.accessibilityValue = nil
            cell.accessibilityTraits = .button
            cell.accessibilityHint = "打开应用日志查看器"
        }

        return cell
    }

    public override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        guard let section = Section(rawValue: indexPath.section) else { return nil }
        switch section {
        case .about:
            return AboutRow(rawValue: indexPath.row) == .website ? indexPath : nil
        case .logs:
            return LogsRow(rawValue: indexPath.row) == .viewLogs ? indexPath : nil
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

        case .logs:
            guard LogsRow(rawValue: indexPath.row) == .viewLogs else { return }
            Self.logger.i("Opening log viewer from Settings")
            let logViewer = LogViewerViewController(store: logStore)
            navigationController?.pushViewController(logViewer, animated: true)
        }
    }
}

private enum LogRowContent {
    static func configuration(title: String, symbolName: String) -> UIListContentConfiguration {
        var content = UIListContentConfiguration.subtitleCell()
        content.text = title
        content.textProperties.font = .preferredFont(forTextStyle: .body)
        content.textProperties.numberOfLines = 0
        content.image = UIImage(systemName: symbolName)
        content.imageProperties.tintColor = .systemBlue
        content.imageProperties.reservedLayoutSize = CGSize(width: 30, height: 0)
        return content
    }
}

private final class LogRetentionCell: UITableViewCell {
    static let reuseIdentifier = "LogRetentionCell"
    static let minimumRowHeight: CGFloat = 56

    private let valueLabel = UILabel()
    private let hourUnitLabel = UILabel()
    private let decreaseButton = RetentionStepperButton(symbolName: "minus", accessibilityLabel: "减少日志保留")
    private let increaseButton = RetentionStepperButton(symbolName: "plus", accessibilityLabel: "增加日志保留")
    private let rowStack = UIStackView()
    private let hapticGenerator = UIImpactFeedbackGenerator(style: .light)
    private var hours = 1
    private var onChange: ((Int) -> Void)?

    init() {
        super.init(style: .default, reuseIdentifier: Self.reuseIdentifier)
        selectionStyle = .none
        isAccessibilityElement = false

        var titleContent = LogRowContent.configuration(title: "日志保留", symbolName: "clock")
        // The surrounding row already supplies the cell's layout margins.
        titleContent.directionalLayoutMargins = .zero
        let titleContentView = UIListContentView(configuration: titleContent)

        valueLabel.font = .preferredFont(forTextStyle: .body)
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.numberOfLines = 0
        valueLabel.textAlignment = .center
        valueLabel.textColor = .label
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)

        hourUnitLabel.text = "小时"
        hourUnitLabel.font = .preferredFont(forTextStyle: .body)
        hourUnitLabel.adjustsFontForContentSizeCategory = true
        hourUnitLabel.textColor = .label
        // The value label already exposes "N 小时" to VoiceOver; avoid reading the unit twice.
        hourUnitLabel.isAccessibilityElement = false
        hourUnitLabel.setContentHuggingPriority(.required, for: .horizontal)

        decreaseButton.addTarget(self, action: #selector(prepareHaptics), for: .touchDown)
        increaseButton.addTarget(self, action: #selector(prepareHaptics), for: .touchDown)
        decreaseButton.addTarget(self, action: #selector(decreaseHours), for: .touchUpInside)
        increaseButton.addTarget(self, action: #selector(increaseHours), for: .touchUpInside)

        let controlStack = UIStackView(arrangedSubviews: [
            decreaseButton, valueLabel, hourUnitLabel, increaseButton
        ])
        controlStack.alignment = .center
        controlStack.spacing = 13
        controlStack.setCustomSpacing(4, after: valueLabel)
        controlStack.translatesAutoresizingMaskIntoConstraints = false

        // Let the container absorb spare row width, keeping the number snug to its content.
        let controlContainer = UIView()
        controlContainer.addSubview(controlStack)
        NSLayoutConstraint.activate([
            controlStack.leadingAnchor.constraint(greaterThanOrEqualTo: controlContainer.leadingAnchor),
            controlStack.trailingAnchor.constraint(equalTo: controlContainer.trailingAnchor),
            controlStack.topAnchor.constraint(equalTo: controlContainer.topAnchor),
            controlStack.bottomAnchor.constraint(equalTo: controlContainer.bottomAnchor),
        ])

        rowStack.addArrangedSubview(titleContentView)
        rowStack.addArrangedSubview(controlContainer)
        rowStack.spacing = 12
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(rowStack)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumRowHeight),
            rowStack.topAnchor.constraint(equalTo: contentView.topAnchor),
            rowStack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            rowStack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            rowStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
        updateLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateLayout()
    }

    func configure(hours: Int, onChange: @escaping (Int) -> Void) {
        self.hours = hours
        self.onChange = onChange
        updateValue()
    }

    private func updateLayout() {
        let usesLargeText = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        rowStack.axis = usesLargeText ? .vertical : .horizontal
        rowStack.alignment = usesLargeText ? .fill : .center
    }

    private func updateValue() {
        valueLabel.text = "\(hours)"
        let accessibleValue = "\(hours) 小时"
        valueLabel.accessibilityLabel = accessibleValue
        decreaseButton.isEnabled = hours > 1
        increaseButton.isEnabled = hours < Int.max
        decreaseButton.accessibilityValue = accessibleValue
        increaseButton.accessibilityValue = accessibleValue
    }

    @objc private func prepareHaptics() {
        hapticGenerator.prepare()
    }

    @objc private func decreaseHours() {
        guard hours > 1 else { return }
        hours -= 1
        hapticGenerator.impactOccurred()
        updateValue()
        onChange?(hours)
    }

    @objc private func increaseHours() {
        guard hours < Int.max else { return }
        hours += 1
        hapticGenerator.impactOccurred()
        updateValue()
        onChange?(hours)
    }
}

private final class RetentionStepperButton: UIButton {
    private static let normalFillColor: UIColor = .tertiarySystemFill
    private static let pressedFillColor = UIColor { traits in
        let alpha: CGFloat = traits.userInterfaceStyle == .dark ? 0.42 : 0.28
        return UIColor(red: 118.0 / 255.0, green: 118.0 / 255.0, blue: 128.0 / 255.0, alpha: alpha)
    }

    private let pillView = UIView()
    private let symbolImageView = UIImageView()

    init(symbolName: String, accessibilityLabel: String) {
        super.init(frame: .zero)
        pillView.backgroundColor = Self.normalFillColor
        pillView.layer.cornerRadius = 6
        pillView.isUserInteractionEnabled = false
        pillView.translatesAutoresizingMaskIntoConstraints = false

        symbolImageView.image = UIImage(
            systemName: symbolName,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        )
        symbolImageView.contentMode = .center
        symbolImageView.tintColor = .systemBlue
        symbolImageView.isUserInteractionEnabled = false
        symbolImageView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(pillView)
        pillView.addSubview(symbolImageView)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 28),
            heightAnchor.constraint(equalToConstant: 44),
            pillView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            pillView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            pillView.leadingAnchor.constraint(equalTo: leadingAnchor),
            pillView.trailingAnchor.constraint(equalTo: trailingAnchor),
            symbolImageView.centerXAnchor.constraint(equalTo: pillView.centerXAnchor),
            symbolImageView.centerYAnchor.constraint(equalTo: pillView.centerYAnchor),
        ])

        self.accessibilityLabel = accessibilityLabel
        self.accessibilityHint = "每次调整 1 小时，超时日志自动删除"
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            guard oldValue != isHighlighted else { return }
            updateAppearance()
        }
    }

    override var isEnabled: Bool {
        didSet {
            guard oldValue != isEnabled else { return }
            updateAppearance()
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.hasDifferentColorAppearance(comparedTo: traitCollection) == true {
            updateAppearance()
        }
    }

    private func updateAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            pillView.backgroundColor = (isHighlighted && isEnabled)
                ? Self.pressedFillColor
                : Self.normalFillColor
            symbolImageView.tintColor = isEnabled ? .systemBlue : .tertiaryLabel
        }
        CATransaction.commit()
    }
}
#endif
