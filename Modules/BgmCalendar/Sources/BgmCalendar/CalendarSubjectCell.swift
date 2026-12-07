// BgmCalendar
// Card cell displaying a subject's cover image, title, rating, and watching count.

#if canImport(UIKit)
import UIKit

/// Grid card cell for a single broadcast subject.
final class CalendarSubjectCell: UICollectionViewCell {
    static let reuseIdentifier = "CalendarSubjectCell"

    static let coverAspectRatio: CGFloat = 1.4
    static let titleFont = UIFont.systemFont(ofSize: 13.5, weight: .regular)
    static let ratingFont = UIFont.systemFont(ofSize: 11, weight: .medium)
    static let metadataFont = UIFont.systemFont(ofSize: 11, weight: .regular)

    private static let cardCornerRadius: CGFloat = 10
    private static let horizontalPadding: CGFloat = 6
    private static let titleTopSpacing: CGFloat = 6
    private static let metadataTopSpacing: CGFloat = 4
    private static let bottomPadding: CGFloat = 8
    private static let revealAnimationDuration: TimeInterval = 0.22

    private static let placeholderIcon: UIImage? = {
        let config = UIImage.SymbolConfiguration(pointSize: 28, weight: .regular)
        return UIImage(systemName: "photo", withConfiguration: config)
    }()

    static func cardHeight(forWidth width: CGFloat) -> CGFloat {
        let coverHeight = ceil(width * coverAspectRatio)
        let titleHeight = ceil(titleFont.lineHeight * 2)
        let metadataHeight = ceil(max(ratingFont.lineHeight, metadataFont.lineHeight))
        return coverHeight + titleHeight + metadataHeight
            + titleTopSpacing + metadataTopSpacing + bottomPadding
    }

    private let coverContainerView: UIView = {
        let view = UIView()
        view.backgroundColor = .tertiarySystemFill
        view.layer.cornerRadius = CalendarSubjectCell.cardCornerRadius
        view.layer.cornerCurve = .continuous
        view.clipsToBounds = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let placeholderImageView: UIImageView = {
        let imageView = UIImageView(image: CalendarSubjectCell.placeholderIcon)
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
        label.font = CalendarSubjectCell.titleFont
        label.textColor = .label
        label.numberOfLines = 2
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private let ratingLabel: UILabel = {
        let label = UILabel()
        label.font = CalendarSubjectCell.ratingFont
        label.textAlignment = .left
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }()

    private let watchingLabel: UILabel = {
        let label = UILabel()
        label.font = CalendarSubjectCell.metadataFont
        label.textColor = .secondaryLabel
        label.textAlignment = .right
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.75
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }()

    private lazy var metadataStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [ratingLabel, watchingLabel])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.distribution = .fill
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private var currentImageURL: URL?
    private var imageTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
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
        ratingLabel.text = nil
        watchingLabel.text = nil
        watchingLabel.isHidden = true
    }

    func configure(
        with subject: CalendarSubject,
        imageLoader: CalendarImageLoader,
        targetSize: CGSize,
        displayScale: CGFloat
    ) {
        titleLabel.text = subject.displayTitle

        if let score = subject.rating?.score, score > 0 {
            ratingLabel.text = String(format: "★ %.1f", score)
            ratingLabel.textColor = .systemOrange
        } else {
            ratingLabel.text = "暂无评分"
            ratingLabel.textColor = .tertiaryLabel
        }

        if let doing = subject.collection?.doing {
            watchingLabel.text = "\(doing)人在看"
            watchingLabel.isHidden = false
        } else {
            watchingLabel.text = nil
            watchingLabel.isHidden = true
        }

        loadCover(
            from: subject.preferredCoverURL,
            imageLoader: imageLoader,
            targetSize: targetSize,
            displayScale: displayScale
        )
    }

    private func setupViews() {
        contentView.backgroundColor = .clear

        coverContainerView.addSubview(placeholderImageView)
        coverContainerView.addSubview(coverImageView)

        contentView.addSubview(coverContainerView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(metadataStackView)

        NSLayoutConstraint.activate([
            coverContainerView.topAnchor.constraint(equalTo: contentView.topAnchor),
            coverContainerView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            coverContainerView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            coverContainerView.heightAnchor.constraint(
                equalTo: coverContainerView.widthAnchor,
                multiplier: Self.coverAspectRatio
            ),

            placeholderImageView.centerXAnchor.constraint(equalTo: coverContainerView.centerXAnchor),
            placeholderImageView.centerYAnchor.constraint(equalTo: coverContainerView.centerYAnchor),

            coverImageView.topAnchor.constraint(equalTo: coverContainerView.topAnchor),
            coverImageView.leadingAnchor.constraint(equalTo: coverContainerView.leadingAnchor),
            coverImageView.trailingAnchor.constraint(equalTo: coverContainerView.trailingAnchor),
            coverImageView.bottomAnchor.constraint(equalTo: coverContainerView.bottomAnchor),

            titleLabel.topAnchor.constraint(
                equalTo: coverContainerView.bottomAnchor,
                constant: Self.titleTopSpacing
            ),
            titleLabel.leadingAnchor.constraint(
                equalTo: contentView.leadingAnchor,
                constant: Self.horizontalPadding
            ),
            titleLabel.trailingAnchor.constraint(
                equalTo: contentView.trailingAnchor,
                constant: -Self.horizontalPadding
            ),

            metadataStackView.topAnchor.constraint(
                greaterThanOrEqualTo: titleLabel.bottomAnchor,
                constant: Self.metadataTopSpacing
            ),
            metadataStackView.leadingAnchor.constraint(
                equalTo: contentView.leadingAnchor,
                constant: Self.horizontalPadding
            ),
            metadataStackView.trailingAnchor.constraint(
                equalTo: contentView.trailingAnchor,
                constant: -Self.horizontalPadding
            ),
            metadataStackView.bottomAnchor.constraint(
                equalTo: contentView.bottomAnchor,
                constant: -Self.bottomPadding
            ),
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
        imageLoader: CalendarImageLoader,
        targetSize: CGSize,
        displayScale: CGFloat
    ) {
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
#endif
