// BgmOnboarding
// Selectable table view cell displaying a recommended search source module.

#if canImport(UIKit)
import UIKit

final class PresetModuleCell: UITableViewCell {
    static let reuseIdentifier = "PresetModuleCell"

    private var representedPackage: String?
    private var iconTask: Task<Void, Never>?

    private let selectionImageView: UIImageView = {
        let view = UIImageView()
        view.contentMode = .scaleAspectFit
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let iconContainerView: UIView = {
        let view = UIView()
        view.backgroundColor = .tertiarySystemFill
        view.layer.cornerRadius = 9
        view.layer.cornerCurve = .continuous
        view.clipsToBounds = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let placeholderImageView: UIImageView = {
        let config = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        let view = UIImageView(image: UIImage(systemName: "shippingbox.fill", withConfiguration: config))
        view.tintColor = .systemBlue
        view.contentMode = .scaleAspectFit
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let iconImageView: UIImageView = {
        let view = UIImageView()
        view.contentMode = .scaleAspectFill
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let nameLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.numberOfLines = 1
        return label
    }()

    private let versionLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .caption1)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.numberOfLines = 1
        return label
    }()

    private let betaBadgeView: UIView = {
        let container = UIView()
        container.backgroundColor = UIColor.systemOrange.withAlphaComponent(0.16)
        container.layer.cornerRadius = 5
        container.layer.cornerCurve = .continuous

        let label = UILabel()
        label.text = "Beta"
        label.font = .systemFont(ofSize: 10.5, weight: .semibold)
        label.textColor = .systemOrange
        label.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 2),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -6),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -2),
        ])
        container.isHidden = true
        return container
    }()

    private let statusBadgeLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 10.5, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private lazy var statusBadgeView: UIView = {
        let container = UIView()
        container.layer.cornerRadius = 5
        container.layer.cornerCurve = .continuous
        container.addSubview(statusBadgeLabel)
        NSLayoutConstraint.activate([
            statusBadgeLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: 2),
            statusBadgeLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
            statusBadgeLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -6),
            statusBadgeLabel.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -2),
        ])
        container.isHidden = true
        return container
    }()

    private let descriptionLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .caption1)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.numberOfLines = 2
        return label
    }()

    private lazy var titleRowStack: UIStackView = {
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let stack = UIStackView(arrangedSubviews: [nameLabel, versionLabel, betaBadgeView, statusBadgeView, spacer])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 6
        return stack
    }()

    private lazy var textStack: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [titleRowStack, descriptionLabel])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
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
        representedPackage = nil
        iconImageView.image = nil
        iconImageView.isHidden = true
        placeholderImageView.isHidden = false
        betaBadgeView.isHidden = true
        statusBadgeView.isHidden = true
        iconContainerView.alpha = 1.0
        textStack.alpha = 1.0
        isUserInteractionEnabled = true
    }

    func configure(
        with item: PresetModuleItem,
        channel: PresetModuleChannel,
        installState: PresetModuleInstallState,
        isSelected: Bool,
        iconLoader: PresetModuleIconLoader = .shared
    ) {
        representedPackage = item.package
        nameLabel.text = item.name
        betaBadgeView.isHidden = (channel != .beta)

        let trimmedDescription = item.description.trimmingCharacters(in: .whitespacesAndNewlines)
        descriptionLabel.text = trimmedDescription
        descriptionLabel.isHidden = trimmedDescription.isEmpty

        let channelNote = channel == .beta ? "，测试版" : ""
        switch installState {
        case .notInstalled:
            versionLabel.text = "v\(item.versionName)"
            statusBadgeView.isHidden = true
            iconContainerView.alpha = 1.0
            textStack.alpha = 1.0
            isUserInteractionEnabled = true
            updateSelectionState(isSelected: isSelected, isUpToDate: false)
            accessibilityTraits = isSelected ? [.button, .selected] : [.button]
            accessibilityLabel = "\(item.name)，版本 \(item.versionName)\(channelNote)"
        case .updateAvailable(let installedVersionName):
            versionLabel.text = "v\(installedVersionName) → v\(item.versionName)"
            statusBadgeLabel.text = "可更新"
            statusBadgeLabel.textColor = .systemBlue
            statusBadgeView.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.14)
            statusBadgeView.isHidden = false
            iconContainerView.alpha = 1.0
            textStack.alpha = 1.0
            isUserInteractionEnabled = true
            updateSelectionState(isSelected: isSelected, isUpToDate: false)
            accessibilityTraits = isSelected ? [.button, .selected] : [.button]
            accessibilityLabel = "\(item.name)，当前版本 \(installedVersionName)，可更新至 \(item.versionName)\(channelNote)"
        case .upToDate:
            versionLabel.text = "v\(item.versionName)"
            statusBadgeLabel.text = "已是最新"
            statusBadgeLabel.textColor = .secondaryLabel
            statusBadgeView.backgroundColor = .tertiarySystemFill
            statusBadgeView.isHidden = false
            iconContainerView.alpha = 0.52
            textStack.alpha = 0.52
            isUserInteractionEnabled = false
            updateSelectionState(isSelected: false, isUpToDate: true)
            accessibilityTraits = [.staticText, .notEnabled]
            accessibilityLabel = "\(item.name)，版本 \(item.versionName)\(channelNote)，已安装最新版本"
        }

        guard let iconURL = item.resolvedIconURL else {
            iconImageView.image = nil
            iconImageView.isHidden = true
            placeholderImageView.isHidden = false
            return
        }

        if let cached = iconLoader.cachedImage(for: iconURL) {
            iconImageView.image = cached
            iconImageView.isHidden = false
            placeholderImageView.isHidden = true
        } else {
            iconImageView.image = nil
            iconImageView.isHidden = true
            placeholderImageView.isHidden = false
            let packageID = item.package
            iconTask = Task { @MainActor [weak self] in
                let loaded = await iconLoader.loadIcon(from: iconURL)
                guard !Task.isCancelled,
                      let self,
                      self.representedPackage == packageID,
                      let loaded else {
                    return
                }
                self.iconImageView.image = loaded
                self.iconImageView.isHidden = false
                self.placeholderImageView.isHidden = true
            }
        }
    }

    private func updateSelectionState(isSelected: Bool, isUpToDate: Bool) {
        let config = UIImage.SymbolConfiguration(pointSize: 21, weight: .regular)
        if isUpToDate {
            selectionImageView.image = UIImage(systemName: "checkmark.circle.fill", withConfiguration: config)
            selectionImageView.tintColor = .systemGray3
        } else {
            let symbolName = isSelected ? "checkmark.circle.fill" : "circle"
            selectionImageView.image = UIImage(systemName: symbolName, withConfiguration: config)
            selectionImageView.tintColor = isSelected ? .systemBlue : .tertiaryLabel
        }
    }

    private func setupViews() {
        nameLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        versionLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        versionLabel.setContentHuggingPriority(.required, for: .horizontal)
        betaBadgeView.setContentCompressionResistancePriority(.required, for: .horizontal)
        betaBadgeView.setContentHuggingPriority(.required, for: .horizontal)
        statusBadgeView.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusBadgeView.setContentHuggingPriority(.required, for: .horizontal)

        iconContainerView.addSubview(placeholderImageView)
        iconContainerView.addSubview(iconImageView)

        contentView.addSubview(selectionImageView)
        contentView.addSubview(iconContainerView)
        contentView.addSubview(textStack)

        NSLayoutConstraint.activate([
            selectionImageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            selectionImageView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            selectionImageView.widthAnchor.constraint(equalToConstant: 24),
            selectionImageView.heightAnchor.constraint(equalToConstant: 24),

            iconContainerView.leadingAnchor.constraint(equalTo: selectionImageView.trailingAnchor, constant: 10),
            iconContainerView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            iconContainerView.widthAnchor.constraint(equalToConstant: 40),
            iconContainerView.heightAnchor.constraint(equalToConstant: 40),

            placeholderImageView.centerXAnchor.constraint(equalTo: iconContainerView.centerXAnchor),
            placeholderImageView.centerYAnchor.constraint(equalTo: iconContainerView.centerYAnchor),

            iconImageView.topAnchor.constraint(equalTo: iconContainerView.topAnchor),
            iconImageView.leadingAnchor.constraint(equalTo: iconContainerView.leadingAnchor),
            iconImageView.trailingAnchor.constraint(equalTo: iconContainerView.trailingAnchor),
            iconImageView.bottomAnchor.constraint(equalTo: iconContainerView.bottomAnchor),

            textStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            textStack.leadingAnchor.constraint(equalTo: iconContainerView.trailingAnchor, constant: 12),
            textStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            textStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
        ])
    }
}
#endif
