#if canImport(UIKit)
import UIKit

/// Table view cell displaying an installed search source with its icon, version/developer subtitle,
/// capability pills, and an enable/disable switch.
final class SourceModuleCell: UITableViewCell {
    static let reuseIdentifier = "SourceModuleCell"

    var onToggleEnabled: ((Bool) -> Void)?

    private var representedPackageName: String?
    private var iconTask: Task<Void, Never>?

    private let iconContainerView: UIView = {
        let view = UIView()
        view.backgroundColor = .secondarySystemBackground
        view.layer.cornerRadius = 10
        view.layer.cornerCurve = .continuous
        view.clipsToBounds = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let iconImageView: UIImageView = {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFill
        imageView.tintColor = .systemBlue
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    private let placeholderImageView: UIImageView = {
        let config = UIImage.SymbolConfiguration(pointSize: 20, weight: .medium)
        let imageView = UIImageView(image: UIImage(systemName: "shippingbox.fill", withConfiguration: config))
        imageView.tintColor = .systemBlue
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    private let nameLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.numberOfLines = 1
        return label
    }()

    private let metaLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.numberOfLines = 1
        return label
    }()

    private let descriptionLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .caption1)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .tertiaryLabel
        label.numberOfLines = 2
        return label
    }()

    private let badgesStackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 6
        return stack
    }()

    private let enableSwitch: UISwitch = {
        let toggle = UISwitch()
        toggle.translatesAutoresizingMaskIntoConstraints = false
        return toggle
    }()

    private lazy var textStackView: UIStackView = {
        let badgesWrapper = UIView()
        badgesStackView.translatesAutoresizingMaskIntoConstraints = false
        badgesWrapper.addSubview(badgesStackView)
        NSLayoutConstraint.activate([
            badgesStackView.topAnchor.constraint(equalTo: badgesWrapper.topAnchor, constant: 2),
            badgesStackView.leadingAnchor.constraint(equalTo: badgesWrapper.leadingAnchor),
            badgesStackView.trailingAnchor.constraint(lessThanOrEqualTo: badgesWrapper.trailingAnchor),
            badgesStackView.bottomAnchor.constraint(equalTo: badgesWrapper.bottomAnchor),
        ])

        let stack = UIStackView(arrangedSubviews: [nameLabel, metaLabel, descriptionLabel, badgesWrapper])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        showsReorderControl = true
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        iconTask?.cancel()
        iconTask = nil
        representedPackageName = nil
        onToggleEnabled = nil
        iconImageView.image = nil
        iconImageView.isHidden = true
        placeholderImageView.isHidden = false
    }

    override func setEditing(_ editing: Bool, animated: Bool) {
        super.setEditing(editing, animated: animated)
        let changes = {
            self.enableSwitch.alpha = editing ? 0 : 1
            self.enableSwitch.isHidden = editing
        }
        if animated {
            UIView.animate(withDuration: 0.2, animations: changes)
        } else {
            changes()
        }
    }

    func configure(
        with record: InstalledSourceRecord,
        store: SourceModuleStore,
        iconLoader: SourceIconLoader = .shared
    ) {
        representedPackageName = record.packageName

        nameLabel.text = record.name
        metaLabel.text = "v\(record.versionName) · \(record.developer) · \(record.packageName)"

        let trimmedDesc = record.description.trimmingCharacters(in: .whitespacesAndNewlines)
        descriptionLabel.text = trimmedDesc
        descriptionLabel.isHidden = trimmedDesc.isEmpty

        enableSwitch.setOn(record.isEnabled, animated: false)
        enableSwitch.accessibilityLabel = "\(record.name) 启用开关"

        let dimmedAlpha: CGFloat = record.isEnabled ? 1.0 : 0.55
        iconContainerView.alpha = dimmedAlpha
        textStackView.alpha = dimmedAlpha

        rebuildBadges(for: record)

        if let cached = iconLoader.cachedImage(for: record) {
            iconImageView.image = cached
            iconImageView.isHidden = false
            placeholderImageView.isHidden = true
        } else {
            iconImageView.image = nil
            iconImageView.isHidden = true
            placeholderImageView.isHidden = false
            let pkg = record.packageName
            iconTask = Task { @MainActor [weak self] in
                let loaded = await iconLoader.loadIcon(for: record, from: store)
                guard !Task.isCancelled,
                      let self,
                      self.representedPackageName == pkg,
                      let loaded else {
                    return
                }
                self.iconImageView.image = loaded
                self.iconImageView.isHidden = false
                self.placeholderImageView.isHidden = true
            }
        }
    }

    // MARK: - Private Setup

    private func setupViews() {
        enableSwitch.addTarget(self, action: #selector(handleSwitchChanged), for: .valueChanged)

        iconContainerView.addSubview(placeholderImageView)
        iconContainerView.addSubview(iconImageView)

        contentView.addSubview(iconContainerView)
        contentView.addSubview(textStackView)
        contentView.addSubview(enableSwitch)

        NSLayoutConstraint.activate([
            iconContainerView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            iconContainerView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            iconContainerView.widthAnchor.constraint(equalToConstant: 44),
            iconContainerView.heightAnchor.constraint(equalToConstant: 44),

            placeholderImageView.centerXAnchor.constraint(equalTo: iconContainerView.centerXAnchor),
            placeholderImageView.centerYAnchor.constraint(equalTo: iconContainerView.centerYAnchor),

            iconImageView.topAnchor.constraint(equalTo: iconContainerView.topAnchor),
            iconImageView.leadingAnchor.constraint(equalTo: iconContainerView.leadingAnchor),
            iconImageView.trailingAnchor.constraint(equalTo: iconContainerView.trailingAnchor),
            iconImageView.bottomAnchor.constraint(equalTo: iconContainerView.bottomAnchor),

            textStackView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            textStackView.leadingAnchor.constraint(equalTo: iconContainerView.trailingAnchor, constant: 12),
            textStackView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),

            enableSwitch.leadingAnchor.constraint(equalTo: textStackView.trailingAnchor, constant: 12),
            enableSwitch.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            enableSwitch.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])

        enableSwitch.setContentHuggingPriority(.required, for: .horizontal)
        enableSwitch.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    private func rebuildBadges(for record: InstalledSourceRecord) {
        badgesStackView.arrangedSubviews.forEach { view in
            badgesStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        for title in record.capabilities.badgeTitles {
            let isCookieTag = (title == "Cookie 验证")
            let tint: UIColor = isCookieTag ? .systemOrange : (record.capabilities.supportsNativeSearch ? .systemBlue : .secondaryLabel)
            badgesStackView.addArrangedSubview(Self.makeBadgeLabel(text: title, tintColor: tint))
        }

        if !record.isCompatible() {
            badgesStackView.addArrangedSubview(Self.makeBadgeLabel(text: "解析器不兼容", tintColor: .systemRed))
        }
    }

    private static func makeBadgeLabel(text: String, tintColor: UIColor) -> UIView {
        let container = UIView()
        container.backgroundColor = tintColor.withAlphaComponent(0.12)
        container.layer.cornerRadius = 5
        container.layer.cornerCurve = .continuous

        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = tintColor
        label.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 2),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -6),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -2),
        ])
        return container
    }

    @objc private func handleSwitchChanged() {
        onToggleEnabled?(enableSwitch.isOn)
    }
}
#endif
