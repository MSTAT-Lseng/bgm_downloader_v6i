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

    static func cardHeight(forWidth width: CGFloat) -> CGFloat {
        let coverHeight = ceil(width * coverAspectRatio)
        let titleHeight = ceil(titleFont.lineHeight * 2)
        let metadataHeight = ceil(max(ratingFont.lineHeight, metadataFont.lineHeight))
        return coverHeight + titleHeight + metadataHeight
            + titleTopSpacing + metadataTopSpacing + bottomPadding
    }

    private let coverImageView: UIImageView = {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .tertiarySystemFill
        imageView.layer.cornerRadius = CalendarSubjectCell.cardCornerRadius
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
        coverImageView.image = nil
        titleLabel.text = nil
        ratingLabel.text = nil
        watchingLabel.text = nil
        watchingLabel.isHidden = true
    }

    func configure(with subject: CalendarSubject, imageLoader: CalendarImageLoader) {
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

        loadCover(from: subject.preferredCoverURL, imageLoader: imageLoader)
    }

    private func setupViews() {
        contentView.backgroundColor = .secondarySystemBackground
        contentView.layer.cornerRadius = Self.cardCornerRadius
        contentView.layer.masksToBounds = true

        contentView.addSubview(coverImageView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(metadataStackView)

        NSLayoutConstraint.activate([
            coverImageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            coverImageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            coverImageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            coverImageView.heightAnchor.constraint(
                equalTo: coverImageView.widthAnchor,
                multiplier: Self.coverAspectRatio
            ),

            titleLabel.topAnchor.constraint(
                equalTo: coverImageView.bottomAnchor,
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

    private func loadCover(from url: URL?, imageLoader: CalendarImageLoader) {
        imageTask?.cancel()
        imageTask = nil
        currentImageURL = url

        guard let url else {
            coverImageView.image = nil
            return
        }

        if let cached = imageLoader.cachedImage(for: url) {
            coverImageView.image = cached
            return
        }

        coverImageView.image = nil
        imageTask = Task { @MainActor [weak self] in
            let image = await imageLoader.loadImage(from: url)
            guard let self, !Task.isCancelled, self.currentImageURL == url else { return }
            self.coverImageView.image = image
        }
    }
}
#endif
