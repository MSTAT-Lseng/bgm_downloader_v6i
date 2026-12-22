// BgmComments
// Flat card rendering a single 吐槽: user, rating, status, time, text and likes.

#if canImport(UIKit)
import BgmCore
import UIKit

/// A small label that draws its text with padding, used for the status badge.
private final class PaddedLabel: UILabel {
    var textInsets = UIEdgeInsets(top: 2, left: 6, bottom: 2, right: 6)

    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines numberOfLines: Int) -> CGRect {
        let insetRect = bounds.inset(by: textInsets)
        let textRect = super.textRect(forBounds: insetRect, limitedToNumberOfLines: numberOfLines)
        let inverted = UIEdgeInsets(
            top: -textInsets.top,
            left: -textInsets.left,
            bottom: -textInsets.bottom,
            right: -textInsets.right
        )
        return textRect.inset(by: inverted)
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: textInsets))
    }
}

/// Loads and caches the small smile GIFs used for comment likes.
private final class CommentEmojiLoader {
    static let shared = CommentEmojiLoader()

    private let session = URLSession.shared
    private let cache = NSCache<NSString, UIImage>()

    func load(emojiID: String) async -> UIImage? {
        let key = emojiID as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let url = URL(string: "https://bgm.tv/img/smiles/tv/\(emojiID).gif") else { return nil }
        do {
            let (data, response) = try await session.data(from: URLRewriteCenter.rewrite(url))
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            guard let image = UIImage(data: data) else { return nil }
            cache.setObject(image, forKey: key)
            return image
        } catch {
            return nil
        }
    }
}

/// Displays one `BangumiComment` as a self-sizing card inside the comments panel.
final class CommentCardView: UIView {
    private static let contentInset: CGFloat = 8

    var onOpenUserProfile: ((URL) -> Void)?

    private var userURL = ""
    private var emojiLoadTasks: [Task<Void, Never>] = []
    private var lastKnownWidth: CGFloat = 0

    private let usernameButton: UIButton = {
        let button = UIButton(type: .system)
        button.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        button.setTitleColor(.label, for: .normal)
        button.contentHorizontalAlignment = .leading
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.addTarget(self, action: #selector(handleUserTapped), for: .touchUpInside)
        return button
    }()

    private let ratingLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .systemOrange
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }()

    private let statusLabel: PaddedLabel = {
        let label = PaddedLabel()
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabel
        label.backgroundColor = .secondarySystemFill
        label.layer.cornerRadius = 5
        label.clipsToBounds = true
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }()

    private let timeLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 12)
        label.textColor = .tertiaryLabel
        return label
    }()

    private let bodyLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 14)
        label.textColor = .label
        label.numberOfLines = 0
        return label
    }()

    private let likesLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .secondaryLabel
        label.setContentHuggingPriority(.required, for: .horizontal)
        return label
    }()

    private let emojiStackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 4
        stack.alignment = .center
        stack.isHidden = true
        return stack
    }()

    private let contentStackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 6
        return stack
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Height derives from the content stack at the current width, so a vertical
    /// stack of cards can size each card correctly (including multiline text).
    override var intrinsicContentSize: CGSize {
        // Use the same insets as the constraints so multiline text wraps
        // exactly as it will in the real layout.
        let totalInset = Self.contentInset * 2
        let width = (bounds.width > 0 ? bounds.width : 375) - totalInset
        let fitting = contentStackView.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.noIntrinsicMetric),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .defaultLow
        )
        return CGSize(width: UIView.noIntrinsicMetric, height: fitting.height + totalInset)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Only re-measure when the available width actually changed, otherwise
        // invalidation inside layout can loop (height change -> layout -> invalidate).
        if abs(bounds.width - lastKnownWidth) > 0.5 {
            lastKnownWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }

    func configure(with comment: BangumiComment, onOpenUserProfile: ((URL) -> Void)?) {
        cancelEmojiLoads()
        self.onOpenUserProfile = onOpenUserProfile
        userURL = comment.userURL

        usernameButton.setTitle(comment.username.isEmpty ? "匿名用户" : comment.username, for: .normal)
        usernameButton.isEnabled = !comment.userURL.isEmpty

        if let rating = comment.rating, rating > 0 {
            ratingLabel.text = "★ \(rating)"
            ratingLabel.isHidden = false
        } else {
            ratingLabel.text = nil
            ratingLabel.isHidden = true
        }

        if let status = comment.interestStatus, !status.isEmpty {
            statusLabel.text = status
            statusLabel.isHidden = false
        } else {
            statusLabel.text = nil
            statusLabel.isHidden = true
        }

        let time = comment.postedAtRaw.isEmpty ? (comment.postedAt ?? "") : comment.postedAtRaw
        timeLabel.text = time
        timeLabel.isHidden = time.isEmpty

        bodyLabel.text = comment.text
        likesLabel.text = "赞 \(comment.likes)"
        configureEmojis(comment.likeEmojis)
        invalidateIntrinsicContentSize()
    }

    // MARK: - Private

    private func setupViews() {
        let headerStack = UIStackView(arrangedSubviews: [usernameButton, ratingLabel, statusLabel])
        headerStack.axis = .horizontal
        headerStack.alignment = .center
        headerStack.spacing = 8

        let footerStack = UIStackView(arrangedSubviews: [likesLabel, emojiStackView])
        footerStack.axis = .horizontal
        footerStack.alignment = .center
        footerStack.spacing = 10

        [headerStack, timeLabel, bodyLabel, footerStack].forEach {
            contentStackView.addArrangedSubview($0)
        }

        contentStackView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentStackView)
        NSLayoutConstraint.activate([
            contentStackView.topAnchor.constraint(equalTo: topAnchor, constant: Self.contentInset),
            contentStackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.contentInset),
            contentStackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.contentInset),
            contentStackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.contentInset),
        ])
    }

    private func configureEmojis(_ ids: [String]) {
        emojiStackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard !ids.isEmpty else {
            emojiStackView.isHidden = true
            return
        }
        emojiStackView.isHidden = false

        for id in ids {
            let imageView = UIImageView()
            imageView.contentMode = .scaleAspectFit
            imageView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                imageView.widthAnchor.constraint(equalToConstant: 18),
                imageView.heightAnchor.constraint(equalToConstant: 18),
            ])
            emojiStackView.addArrangedSubview(imageView)

            let task = Task { @MainActor [weak self, weak imageView] in
                let image = await CommentEmojiLoader.shared.load(emojiID: id)
                guard !Task.isCancelled, let imageView, imageView.image == nil else { return }
                imageView.image = image
                self?.emojiLoadTasks.removeAll { $0.isCancelled }
            }
            emojiLoadTasks.append(task)
        }
    }

    private func cancelEmojiLoads() {
        emojiLoadTasks.forEach { $0.cancel() }
        emojiLoadTasks.removeAll()
    }

    @objc
    private func handleUserTapped() {
        guard !userURL.isEmpty, let url = URL(string: userURL) else { return }
        onOpenUserProfile?(url)
    }
}
#endif
