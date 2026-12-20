// BgmSearch
// Table cell displaying a search result: cover image, titles, air date, and rating.

#if canImport(UIKit)
import UIKit

/// List cell for a single search result subject.
final class SearchResultCell: UITableViewCell {
    static let reuseIdentifier = "SearchResultCell"

    private static let coverWidth: CGFloat = 72
    private static let coverAspectRatio: CGFloat = 1.4
    private static let coverCornerRadius: CGFloat = 8
    private static let horizontalPadding: CGFloat = 16
    private static let verticalPadding: CGFloat = 10
    private static let coverSpacing: CGFloat = 12
    private static let metadataSpacing: CGFloat = 4

    private static let placeholderIcon: UIImage? = {
        let config = UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)
        return UIImage(systemName: "photo", withConfiguration: config)
    }()

    static var rowHeight: CGFloat {
        ceil(coverWidth * coverAspectRatio) + verticalPadding * 2
    }

    private let coverContainerView: UIView = {
        let view = UIView()
        view.backgroundColor = .tertiarySystemFill
        view.layer.cornerRadius = SearchResultCell.coverCornerRadius
        view.layer.cornerCurve = .continuous
        view.clipsToBounds = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let placeholderImageView: UIImageView = {
        let imageView = UIImageView(image: SearchResultCell.placeholderIcon)
        imageView.tintColor = .tertiaryLabel
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    private let coverImageView: UIImageView = {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 16, weight: .medium)
        label.textColor = .label
        label.numberOfLines = 2
        label.lineBreakMode = .byTruncatingTail
        return label
    }()

    private let originalTitleLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 13, weight: .regular)
        label.textColor = .secondaryLabel
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        return label
    }()

    private let airDateLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        label.textColor = .secondaryLabel
        return label
    }()

    private let ratingLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 13, weight: .medium)
        return label
    }()

    private lazy var metadataStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [airDateLabel, ratingLabel])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 10
        return stack
    }()

    private lazy var textStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [titleLabel, originalTitleLabel, metadataStackView])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = Self.metadataSpacing
        stack.setCustomSpacing(8, after: originalTitleLabel)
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
        coverImageView.image = nil
        placeholderImageView.isHidden = false
        titleLabel.text = nil
        originalTitleLabel.text = nil
        airDateLabel.text = nil
        ratingLabel.text = nil
    }

    func configure(
        with subject: SearchSubject,
        imageLoader: SearchImageLoader,
        displayScale: CGFloat
    ) {
        let title = subject.displayTitle
        titleLabel.text = title

        let originalTitle = subject.name.trimmingCharacters(in: .whitespacesAndNewlines)
        originalTitleLabel.text = originalTitle
        originalTitleLabel.isHidden = originalTitle.isEmpty || originalTitle == title

        let airDate = subject.date?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        airDateLabel.text = airDate.isEmpty ? "放送日期未知" : airDate
        airDateLabel.textColor = airDate.isEmpty ? .tertiaryLabel : .secondaryLabel

        if let score = subject.rating?.score, score > 0 {
            let total = subject.rating?.total ?? 0
            ratingLabel.text = total > 0
                ? String(format: "★ %.1f（%d人）", score, total)
                : String(format: "★ %.1f", score)
            ratingLabel.textColor = .systemOrange
        } else {
            ratingLabel.text = "暂无评分"
            ratingLabel.textColor = .tertiaryLabel
        }

        loadCover(
            from: subject.preferredCoverURL,
            imageLoader: imageLoader,
            displayScale: displayScale
        )
    }

    private func setupViews() {
        backgroundColor = .systemBackground
        accessoryType = .disclosureIndicator

        coverContainerView.addSubview(placeholderImageView)
        coverContainerView.addSubview(coverImageView)
        contentView.addSubview(coverContainerView)
        contentView.addSubview(textStackView)

        NSLayoutConstraint.activate([
            coverContainerView.leadingAnchor.constraint(
                equalTo: contentView.layoutMarginsGuide.leadingAnchor
            ),
            coverContainerView.topAnchor.constraint(
                equalTo: contentView.topAnchor,
                constant: Self.verticalPadding
            ),
            coverContainerView.widthAnchor.constraint(equalToConstant: Self.coverWidth),
            coverContainerView.heightAnchor.constraint(
                equalTo: coverContainerView.widthAnchor,
                multiplier: Self.coverAspectRatio
            ),
            coverContainerView.bottomAnchor.constraint(
                lessThanOrEqualTo: contentView.bottomAnchor,
                constant: -Self.verticalPadding
            ),

            placeholderImageView.centerXAnchor.constraint(equalTo: coverContainerView.centerXAnchor),
            placeholderImageView.centerYAnchor.constraint(equalTo: coverContainerView.centerYAnchor),

            coverImageView.topAnchor.constraint(equalTo: coverContainerView.topAnchor),
            coverImageView.leadingAnchor.constraint(equalTo: coverContainerView.leadingAnchor),
            coverImageView.trailingAnchor.constraint(equalTo: coverContainerView.trailingAnchor),
            coverImageView.bottomAnchor.constraint(equalTo: coverContainerView.bottomAnchor),

            textStackView.leadingAnchor.constraint(
                equalTo: coverContainerView.trailingAnchor,
                constant: Self.coverSpacing
            ),
            textStackView.trailingAnchor.constraint(
                equalTo: contentView.layoutMarginsGuide.trailingAnchor
            ),
            // The text block is vertically centered against the cover, and stays
            // inside the cover bounds when the titles wrap onto several lines.
            textStackView.centerYAnchor.constraint(
                equalTo: coverContainerView.centerYAnchor
            ),
            textStackView.topAnchor.constraint(
                greaterThanOrEqualTo: coverContainerView.topAnchor
            ),
            textStackView.bottomAnchor.constraint(
                lessThanOrEqualTo: coverContainerView.bottomAnchor
            ),
        ])
    }

    private func loadCover(
        from url: URL?,
        imageLoader: SearchImageLoader,
        displayScale: CGFloat
    ) {
        imageTask?.cancel()
        imageTask = nil
        currentImageURL = url

        guard let url else {
            coverImageView.image = nil
            placeholderImageView.isHidden = false
            return
        }

        let targetSize = CGSize(
            width: Self.coverWidth,
            height: ceil(Self.coverWidth * Self.coverAspectRatio)
        )
        if let cached = imageLoader.cachedImage(for: url, targetSize: targetSize, scale: displayScale) {
            coverImageView.image = cached
            placeholderImageView.isHidden = true
            return
        }

        coverImageView.image = nil
        placeholderImageView.isHidden = false
        imageTask = Task { @MainActor [weak self] in
            let image = await imageLoader.loadImage(
                from: url,
                targetSize: targetSize,
                scale: displayScale
            )
            guard let self, !Task.isCancelled, self.currentImageURL == url else { return }
            if let image {
                self.coverImageView.image = image
                self.placeholderImageView.isHidden = true
            }
        }
    }
}
#endif
