// BgmSubjectDetail
// Horizontal character carousel section and reusable top-aligned avatar view.

#if canImport(UIKit)
import UIKit

/// Loading and presentation state for `SubjectCharacterSectionView`.
enum SubjectCharacterSectionState {
    case loading
    case loaded([SubjectCharacter])
    case failed(String)
}

/// Avatar view that applies top-biased aspect-fill for portrait images so faces stay framed.
final class TopAlignedAvatarImageView: UIView {
    private static let placeholderIcon: UIImage? = {
        let config = UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)
        return UIImage(systemName: "person.fill", withConfiguration: config)
    }()

    var isCircular: Bool {
        didSet { updateCornerRadius() }
    }

    var fixedCornerRadius: CGFloat {
        didSet { updateCornerRadius() }
    }

    var image: UIImage? {
        didSet {
            imageView.image = image
            placeholderImageView.isHidden = image != nil
            imageView.isHidden = image == nil
            setNeedsLayout()
        }
    }

    private let imageView: UIImageView = {
        let view = UIImageView()
        view.contentMode = .scaleToFill
        view.clipsToBounds = true
        view.isHidden = true
        return view
    }()

    private let placeholderImageView: UIImageView = {
        let view = UIImageView(image: TopAlignedAvatarImageView.placeholderIcon)
        view.tintColor = .tertiaryLabel
        view.contentMode = .scaleAspectFit
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    init(isCircular: Bool = true, cornerRadius: CGFloat = 0) {
        self.isCircular = isCircular
        self.fixedCornerRadius = cornerRadius
        super.init(frame: .zero)
        clipsToBounds = true
        backgroundColor = .tertiarySystemFill
        layer.cornerCurve = .continuous

        addSubview(placeholderImageView)
        addSubview(imageView)
        NSLayoutConstraint.activate([
            placeholderImageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            placeholderImageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            placeholderImageView.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.48),
            placeholderImageView.heightAnchor.constraint(equalTo: heightAnchor, multiplier: 0.48),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateCornerRadius()
        layoutAvatarImage()
    }

    func applyPlaceholderColors(background: UIColor, iconTint: UIColor) {
        backgroundColor = background
        placeholderImageView.tintColor = iconTint
    }

    private func updateCornerRadius() {
        layer.cornerRadius = isCircular ? min(bounds.width, bounds.height) / 2.0 : fixedCornerRadius
    }

    private func layoutAvatarImage() {
        guard let image, image.size.width > 0, image.size.height > 0,
              bounds.width > 0, bounds.height > 0
        else {
            imageView.frame = bounds
            return
        }

        let viewWidth = bounds.width
        let viewHeight = bounds.height
        let imageAspect = image.size.width / image.size.height
        let viewAspect = viewWidth / viewHeight

        let scaledWidth: CGFloat
        let scaledHeight: CGFloat
        let originX: CGFloat
        let originY: CGFloat

        if imageAspect > viewAspect {
            // Landscape or wider than frame: fill vertically and center horizontally.
            scaledHeight = viewHeight
            scaledWidth = viewHeight * imageAspect
            originX = -(scaledWidth - viewWidth) / 2.0
            originY = 0
        } else {
            // Portrait or taller than frame: bias toward the top to keep faces visible.
            scaledWidth = viewWidth
            scaledHeight = viewWidth / imageAspect
            originX = 0
            let excessHeight = scaledHeight - viewHeight
            originY = -min(excessHeight * 0.12, excessHeight)
        }

        imageView.frame = CGRect(x: originX, y: originY, width: scaledWidth, height: scaledHeight)
    }
}

/// Overview section displaying subject characters in a horizontal scrollable row.
final class SubjectCharacterSectionView: UIView {
    private static let cellIdentifier = "CharacterCell"
    private static let itemWidth: CGFloat = 80
    private static let itemHeight: CGFloat = 110
    private static let itemSpacing: CGFloat = 12

    var onSelectCharacter: ((SubjectCharacter) -> Void)?
    var onRetryTapped: (() -> Void)?

    private var characters: [SubjectCharacter] = []
    private var currentPalette: SubjectThemePalette?

    private let contentStack: UIStackView = {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private let headerTitleLabel: UILabel = {
        let label = UILabel()
        label.text = "角色"
        label.font = .systemFont(ofSize: 19, weight: .medium)
        label.textColor = .label
        return label
    }()

    private let countLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        label.textColor = .secondaryLabel
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.isHidden = true
        return label
    }()

    private lazy var headerRow: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [headerTitleLabel, countLabel])
        stack.axis = .horizontal
        stack.alignment = .lastBaseline
        stack.spacing = 8
        return stack
    }()

    private lazy var collectionView: UICollectionView = {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = Self.itemSpacing
        layout.minimumInteritemSpacing = 0
        layout.itemSize = CGSize(width: Self.itemWidth, height: Self.itemHeight)

        let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
        view.backgroundColor = .clear
        view.showsHorizontalScrollIndicator = false
        view.alwaysBounceHorizontal = true
        view.clipsToBounds = false
        view.dataSource = self
        view.delegate = self
        view.register(CharacterCell.self, forCellWithReuseIdentifier: Self.cellIdentifier)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.isHidden = true
        return view
    }()

    private let loadingIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.hidesWhenStopped = true
        indicator.translatesAutoresizingMaskIntoConstraints = false
        return indicator
    }()

    private lazy var loadingContainer: UIView = {
        let container = UIView()
        container.isHidden = true
        container.addSubview(loadingIndicator)
        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 72),
            loadingIndicator.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        return container
    }()

    private let emptyLabel: UILabel = {
        let label = UILabel()
        label.text = "暂无角色信息"
        label.font = .systemFont(ofSize: 14.5)
        label.textColor = .secondaryLabel
        label.isHidden = true
        return label
    }()

    private let errorLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 14)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    private lazy var retryButton: UIButton = {
        var config = UIButton.Configuration.tinted()
        config.cornerStyle = .medium
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)
        var titleAttributes = AttributeContainer()
        titleAttributes.font = UIFont.systemFont(ofSize: 14, weight: .medium)
        config.attributedTitle = AttributedString("重试", attributes: titleAttributes)

        let button = UIButton(configuration: config)
        button.addTarget(self, action: #selector(handleRetryTapped), for: .touchUpInside)
        return button
    }()

    private lazy var errorStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [errorLabel, retryButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.isHidden = true
        return stack
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
        configure(state: .loading)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(state: SubjectCharacterSectionState) {
        switch state {
        case .loading:
            loadingContainer.isHidden = false
            loadingIndicator.startAnimating()
            countLabel.isHidden = true
            collectionView.isHidden = true
            emptyLabel.isHidden = true
            errorStackView.isHidden = true

        case .failed(let message):
            loadingIndicator.stopAnimating()
            loadingContainer.isHidden = true
            countLabel.isHidden = true
            collectionView.isHidden = true
            emptyLabel.isHidden = true
            errorLabel.text = message
            errorStackView.isHidden = false

        case .loaded(let items):
            loadingIndicator.stopAnimating()
            loadingContainer.isHidden = true
            errorStackView.isHidden = true
            characters = items

            guard !items.isEmpty else {
                countLabel.isHidden = true
                collectionView.isHidden = true
                emptyLabel.isHidden = false
                collectionView.reloadData()
                return
            }

            emptyLabel.isHidden = true
            countLabel.isHidden = false
            countLabel.text = "共 \(items.count) 位"
            collectionView.isHidden = false
            collectionView.reloadData()
        }
    }

    func applyTheme(_ palette: SubjectThemePalette?) {
        currentPalette = palette
        let primary = palette?.primaryTextColor ?? .label
        let secondary = palette?.secondaryTextColor ?? .secondaryLabel
        let tertiary = palette?.tertiaryTextColor ?? .tertiaryLabel

        headerTitleLabel.textColor = primary
        countLabel.textColor = secondary
        emptyLabel.textColor = secondary
        errorLabel.textColor = secondary
        loadingIndicator.color = secondary

        if var config = retryButton.configuration {
            config.baseForegroundColor = palette?.accentColor
            config.baseBackgroundColor = palette?.accentColor
            retryButton.configuration = config
        }

        for cell in collectionView.visibleCells {
            if let characterCell = cell as? CharacterCell {
                characterCell.applyColors(
                    primaryText: primary,
                    secondaryText: secondary,
                    placeholderBackground: palette?.metadataPillBackgroundColor ?? .tertiarySystemFill,
                    placeholderIcon: tertiary
                )
            }
        }
    }

    // MARK: - Setup

    private func setupViews() {
        contentStack.addArrangedSubview(headerRow)
        contentStack.addArrangedSubview(collectionView)
        contentStack.addArrangedSubview(loadingContainer)
        contentStack.addArrangedSubview(emptyLabel)
        contentStack.addArrangedSubview(errorStackView)

        addSubview(contentStack)
        NSLayoutConstraint.activate([
            collectionView.heightAnchor.constraint(equalToConstant: Self.itemHeight),

            contentStack.topAnchor.constraint(equalTo: topAnchor),
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @objc
    private func handleRetryTapped() {
        onRetryTapped?()
    }
}

extension SubjectCharacterSectionView: UICollectionViewDataSource, UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        characters.count
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: Self.cellIdentifier,
            for: indexPath
        ) as? CharacterCell else {
            return UICollectionViewCell()
        }
        let character = characters[indexPath.item]
        cell.configure(
            with: character,
            scale: traitCollection.displayScale > 0 ? traitCollection.displayScale : UIScreen.main.scale
        )
        cell.applyColors(
            primaryText: currentPalette?.primaryTextColor ?? .label,
            secondaryText: currentPalette?.secondaryTextColor ?? .secondaryLabel,
            placeholderBackground: currentPalette?.metadataPillBackgroundColor ?? .tertiarySystemFill,
            placeholderIcon: currentPalette?.tertiaryTextColor ?? .tertiaryLabel
        )
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard characters.indices.contains(indexPath.item) else { return }
        onSelectCharacter?(characters[indexPath.item])
    }
}

// MARK: - Character Cell

private final class CharacterCell: UICollectionViewCell {
    private static let avatarSize: CGFloat = 64
    private static let targetAvatarPixelPointSize = CGSize(width: 96, height: 96)

    private var imageTask: Task<Void, Never>?
    private var currentImageURL: URL?

    private let avatarView: TopAlignedAvatarImageView = {
        let view = TopAlignedAvatarImageView(isCircular: true)
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let nameLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .label
        label.textAlignment = .center
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private let subtitleLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 11.5, weight: .regular)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(
                withDuration: 0.14,
                delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.avatarView.transform = self.isHighlighted
                    ? CGAffineTransform(scaleX: 0.94, y: 0.94)
                    : .identity
                self.contentView.alpha = self.isHighlighted ? 0.72 : 1.0
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        imageTask?.cancel()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageTask?.cancel()
        imageTask = nil
        currentImageURL = nil
        avatarView.image = nil
        avatarView.transform = .identity
        contentView.alpha = 1.0
        nameLabel.text = nil
        subtitleLabel.text = nil
    }

    func configure(with character: SubjectCharacter, scale: CGFloat) {
        nameLabel.text = character.displayName
        let subtitle = character.subtitleText
        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = subtitle.isEmpty

        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = subtitle.isEmpty
            ? character.displayName
            : "\(character.displayName)，\(subtitle)"
        accessibilityHint = "点击查看角色详情"

        imageTask?.cancel()
        imageTask = nil
        currentImageURL = character.images?.preferredAvatarURL

        guard let url = currentImageURL else {
            avatarView.image = nil
            return
        }

        if let cached = SubjectCoverImageLoader.shared.cachedImage(
            for: url,
            targetSize: Self.targetAvatarPixelPointSize,
            scale: scale
        ) {
            avatarView.image = cached
            return
        }

        avatarView.image = nil
        imageTask = Task { @MainActor [weak self] in
            let image = await SubjectCoverImageLoader.shared.loadImage(
                from: url,
                targetSize: Self.targetAvatarPixelPointSize,
                scale: scale,
                priority: .utility
            )
            guard let self, !Task.isCancelled, self.currentImageURL == url else { return }
            self.avatarView.image = image
        }
    }

    func applyColors(
        primaryText: UIColor,
        secondaryText: UIColor,
        placeholderBackground: UIColor,
        placeholderIcon: UIColor
    ) {
        nameLabel.textColor = primaryText
        subtitleLabel.textColor = secondaryText
        avatarView.applyPlaceholderColors(background: placeholderBackground, iconTint: placeholderIcon)
    }

    private func setupViews() {
        contentView.addSubview(avatarView)
        contentView.addSubview(nameLabel)
        contentView.addSubview(subtitleLabel)

        NSLayoutConstraint.activate([
            avatarView.topAnchor.constraint(equalTo: contentView.topAnchor),
            avatarView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: Self.avatarSize),
            avatarView.heightAnchor.constraint(equalToConstant: Self.avatarSize),

            nameLabel.topAnchor.constraint(equalTo: avatarView.bottomAnchor, constant: 8),
            nameLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            nameLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            subtitleLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            subtitleLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor),
        ])
    }
}
#endif
