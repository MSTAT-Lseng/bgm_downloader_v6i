// BgmFavorite
// Single-column list cell displaying a favorited subject's cover, title,
// collection status badge, personal rating, comment preview, and update time.

#if canImport(UIKit)
import UIKit

/// Table cell representing a single favorited subject.
final class FavoriteSubjectCell: UITableViewCell {
    static let reuseIdentifier = "FavoriteSubjectCell"

    static let coverWidth: CGFloat = 72
    static let coverAspectRatio: CGFloat = 1.4
    static var coverTargetSize: CGSize {
        CGSize(width: coverWidth, height: ceil(coverWidth * coverAspectRatio))
    }

    private static let verticalPadding: CGFloat = 12
    private static let horizontalPadding: CGFloat = 16
    private static let coverCornerRadius: CGFloat = 8
    private static let revealAnimationDuration: TimeInterval = 0.22

    private static let placeholderIcon: UIImage? = {
        let config = UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)
        return UIImage(systemName: "photo", withConfiguration: config)
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private let coverContainerView: UIView = {
        let view = UIView()
        view.backgroundColor = .tertiarySystemFill
        view.layer.cornerRadius = FavoriteSubjectCell.coverCornerRadius
        view.layer.cornerCurve = .continuous
        view.clipsToBounds = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let placeholderImageView: UIImageView = {
        let imageView = UIImageView(image: FavoriteSubjectCell.placeholderIcon)
        imageView.tintColor = .tertiaryLabel
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    private let coverImageView: UIImageView = {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .clear
        imageView.alpha = 0
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 16, weight: .semibold)
        label.textColor = .label
        label.numberOfLines = 2
        label.lineBreakMode = .byTruncatingTail
        return label
    }()

    private let statusBadgeLabel: PaddingLabel = {
        let label = PaddingLabel(insets: UIEdgeInsets(top: 3, left: 8, bottom: 3, right: 8))
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.layer.cornerRadius = 6
        label.layer.cornerCurve = .continuous
        label.clipsToBounds = true
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }()

    private let ratingLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
        label.textColor = .systemOrange
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }()

    private let commentLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 13.5, weight: .regular)
        label.textColor = .secondaryLabel
        label.numberOfLines = 2
        label.lineBreakMode = .byTruncatingTail
        return label
    }()

    private let updatedDateLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        label.textColor = .tertiaryLabel
        return label
    }()

    private lazy var statusRowStackView: UIStackView = {
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let stack = UIStackView(arrangedSubviews: [statusBadgeLabel, ratingLabel, spacer])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 8
        return stack
    }()

    private lazy var infoStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [
            titleLabel,
            statusRowStackView,
            commentLabel,
            updatedDateLabel,
        ])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private var currentImageURL: URL?
    private var imageTask: Task<Void, Never>?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageTask?.cancel()
        imageTask = nil
        currentImageURL = nil
        resetCoverToPlaceholder()
        titleLabel.text = nil
        titleLabel.textColor = .label
        statusBadgeLabel.text = nil
        ratingLabel.text = nil
        ratingLabel.isHidden = true
        commentLabel.text = nil
        commentLabel.isHidden = true
        updatedDateLabel.text = nil
    }

    func configure(
        entry: FavoriteEntry,
        metadata: FavoriteSubjectMetadata?,
        isLoadingMetadata: Bool,
        imageLoader: FavoriteCoverImageLoader,
        displayScale: CGFloat
    ) {
        if let title = metadata?.title.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            titleLabel.text = title
            titleLabel.textColor = .label
        } else if isLoadingMetadata {
            titleLabel.text = "加载中 (#\(entry.subjectID))"
            titleLabel.textColor = .secondaryLabel
        } else {
            titleLabel.text = "条目 #\(entry.subjectID)"
            titleLabel.textColor = .label
        }

        let accent = entry.status.accentColor
        statusBadgeLabel.text = entry.status.displayName
        statusBadgeLabel.textColor = accent
        statusBadgeLabel.backgroundColor = accent.withAlphaComponent(0.14)

        if let rating = entry.rating {
            ratingLabel.text = "★ \(rating)/10"
            ratingLabel.isHidden = false
        } else {
            ratingLabel.text = nil
            ratingLabel.isHidden = true
        }

        let trimmedComment = entry.comment?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedComment.isEmpty {
            commentLabel.text = trimmedComment
            commentLabel.isHidden = false
        } else {
            commentLabel.text = nil
            commentLabel.isHidden = true
        }

        updatedDateLabel.text = "更新于 \(Self.dateFormatter.string(from: entry.updatedAt))"

        loadCover(
            from: metadata?.coverURL,
            imageLoader: imageLoader,
            targetSize: Self.coverTargetSize,
            displayScale: displayScale
        )
    }

    private func setupViews() {
        accessoryType = .disclosureIndicator
        backgroundColor = .systemBackground

        coverContainerView.addSubview(placeholderImageView)
        coverContainerView.addSubview(coverImageView)

        contentView.addSubview(coverContainerView)
        contentView.addSubview(infoStackView)

        let coverHeight = ceil(Self.coverWidth * Self.coverAspectRatio)

        // Both columns share the same vertical center. Padding stays flexible so
        // the cell can grow when the text column is taller than the cover.
        let coverTopConstraint = coverContainerView.topAnchor.constraint(
            greaterThanOrEqualTo: contentView.topAnchor,
            constant: Self.verticalPadding
        )
        coverTopConstraint.priority = .defaultHigh
        let coverBottomConstraint = coverContainerView.bottomAnchor.constraint(
            lessThanOrEqualTo: contentView.bottomAnchor,
            constant: -Self.verticalPadding
        )
        coverBottomConstraint.priority = .defaultHigh

        let infoTopConstraint = infoStackView.topAnchor.constraint(
            greaterThanOrEqualTo: contentView.topAnchor,
            constant: Self.verticalPadding
        )
        infoTopConstraint.priority = .defaultHigh
        let infoBottomConstraint = infoStackView.bottomAnchor.constraint(
            lessThanOrEqualTo: contentView.bottomAnchor,
            constant: -Self.verticalPadding
        )
        infoBottomConstraint.priority = .defaultHigh

        let minContentHeightConstraint = contentView.heightAnchor.constraint(
            greaterThanOrEqualToConstant: coverHeight + Self.verticalPadding * 2
        )
        minContentHeightConstraint.priority = .defaultHigh

        NSLayoutConstraint.activate([
            coverContainerView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            coverContainerView.leadingAnchor.constraint(
                equalTo: contentView.leadingAnchor,
                constant: Self.horizontalPadding
            ),
            coverContainerView.widthAnchor.constraint(equalToConstant: Self.coverWidth),
            coverContainerView.heightAnchor.constraint(equalToConstant: coverHeight),
            coverTopConstraint,
            coverBottomConstraint,

            placeholderImageView.centerXAnchor.constraint(equalTo: coverContainerView.centerXAnchor),
            placeholderImageView.centerYAnchor.constraint(equalTo: coverContainerView.centerYAnchor),

            coverImageView.topAnchor.constraint(equalTo: coverContainerView.topAnchor),
            coverImageView.leadingAnchor.constraint(equalTo: coverContainerView.leadingAnchor),
            coverImageView.trailingAnchor.constraint(equalTo: coverContainerView.trailingAnchor),
            coverImageView.bottomAnchor.constraint(equalTo: coverContainerView.bottomAnchor),

            infoStackView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            infoStackView.leadingAnchor.constraint(
                equalTo: coverContainerView.trailingAnchor,
                constant: 12
            ),
            infoStackView.trailingAnchor.constraint(
                equalTo: contentView.trailingAnchor,
                constant: -8
            ),
            infoTopConstraint,
            infoBottomConstraint,
            minContentHeightConstraint,
        ])
    }

    private func resetCoverToPlaceholder() {
        coverImageView.layer.removeAllAnimations()
        placeholderImageView.layer.removeAllAnimations()
        coverImageView.image = nil
        coverImageView.alpha = 0
        placeholderImageView.alpha = 1
        placeholderImageView.isHidden = false
    }

    private func showCover(_ image: UIImage, animated: Bool) {
        coverImageView.layer.removeAllAnimations()
        placeholderImageView.layer.removeAllAnimations()
        coverImageView.image = image

        guard animated else {
            coverImageView.alpha = 1
            placeholderImageView.alpha = 0
            placeholderImageView.isHidden = true
            return
        }

        coverImageView.alpha = 0
        placeholderImageView.isHidden = false
        placeholderImageView.alpha = 1

        UIView.animate(
            withDuration: Self.revealAnimationDuration,
            delay: 0,
            options: [.curveEaseOut, .allowUserInteraction]
        ) {
            self.coverImageView.alpha = 1
            self.placeholderImageView.alpha = 0
        } completion: { finished in
            if finished, self.coverImageView.image != nil {
                self.placeholderImageView.isHidden = true
            }
        }
    }

    private func loadCover(
        from url: URL?,
        imageLoader: FavoriteCoverImageLoader,
        targetSize: CGSize,
        displayScale: CGFloat
    ) {
        if currentImageURL == url, coverImageView.image != nil {
            return
        }
        imageTask?.cancel()
        imageTask = nil
        currentImageURL = url

        guard let url else {
            resetCoverToPlaceholder()
            return
        }

        if let cached = imageLoader.cachedImage(for: url, targetSize: targetSize, scale: displayScale) {
            showCover(cached, animated: false)
            return
        }

        resetCoverToPlaceholder()
        imageTask = Task { @MainActor [weak self] in
            let image = await imageLoader.loadImage(
                from: url,
                targetSize: targetSize,
                scale: displayScale,
                priority: .userInitiated
            )
            guard let self, !Task.isCancelled, self.currentImageURL == url else { return }
            if let image {
                self.showCover(image, animated: true)
            }
        }
    }
}

/// Label with internal padding used for status pill badges.
private final class PaddingLabel: UILabel {
    private let insets: UIEdgeInsets

    init(insets: UIEdgeInsets) {
        self.insets = insets
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(
            width: size.width + insets.left + insets.right,
            height: size.height + insets.top + insets.bottom
        )
    }
}
#endif
