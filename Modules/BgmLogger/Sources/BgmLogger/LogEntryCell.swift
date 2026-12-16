// BgmLogger
// Table view cell displaying a single structured log entry in the log viewer.

#if canImport(UIKit)
import UIKit

extension LogLevel {
    var badgeColor: UIColor {
        switch self {
        case .verbose: return .systemGray
        case .info: return .systemBlue
        case .warning: return .systemOrange
        case .error: return .systemRed
        }
    }
}

final class LogEntryCell: UITableViewCell {
    static let reuseIdentifier = "BgmLogger.LogEntryCell"

    private let levelBadgeLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedSystemFont(ofSize: 11, weight: .bold)
        label.textAlignment = .center
        label.layer.cornerRadius = 5
        label.layer.cornerCurve = .continuous
        label.clipsToBounds = true
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private let moduleLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }()

    private let timestampLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        label.textColor = .tertiaryLabel
        label.textAlignment = .right
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }()

    private let messageLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.numberOfLines = 3
        label.lineBreakMode = .byTruncatingTail
        return label
    }()

    private let locationLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        label.textColor = .tertiaryLabel
        label.lineBreakMode = .byTruncatingMiddle
        return label
    }()

    private let bottomSeparatorView: UIView = {
        let view = UIView()
        view.backgroundColor = .systemGray2
        view.isUserInteractionEnabled = false
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        accessoryType = .disclosureIndicator

        let headerRow = UIStackView(arrangedSubviews: [levelBadgeLabel, moduleLabel, timestampLabel])
        headerRow.axis = .horizontal
        headerRow.alignment = .center
        headerRow.spacing = 8

        let contentStack = UIStackView(arrangedSubviews: [headerRow, messageLabel, locationLabel])
        contentStack.axis = .vertical
        contentStack.alignment = .fill
        contentStack.spacing = 4
        contentStack.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(contentStack)
        addSubview(bottomSeparatorView)

        NSLayoutConstraint.activate([
            bottomSeparatorView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            bottomSeparatorView.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomSeparatorView.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomSeparatorView.heightAnchor.constraint(equalToConstant: 1 / max(1, traitCollection.displayScale)),

            levelBadgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 22),
            levelBadgeLabel.heightAnchor.constraint(equalToConstant: 18),

            contentStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            contentStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            contentStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
        ])
    }

    func configure(with entry: LogEntry) {
        let accent = entry.level.badgeColor
        levelBadgeLabel.text = entry.level.shortCode
        levelBadgeLabel.textColor = accent
        levelBadgeLabel.backgroundColor = accent.withAlphaComponent(0.14)

        moduleLabel.text = entry.module
        timestampLabel.text = entry.compactTimestamp
        messageLabel.text = entry.message
        locationLabel.text = entry.location

        isAccessibilityElement = true
        accessibilityLabel = "\(entry.level.displayName)，模块 \(entry.module)，\(entry.compactTimestamp)"
        accessibilityValue = entry.message
        accessibilityHint = "查看日志详情"
    }
}
#endif
