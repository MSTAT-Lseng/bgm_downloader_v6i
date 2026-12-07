// BgmSubjectDetail
// Five-star rating bar converting a 0-10 Bangumi score into full, half, and empty stars.

#if canImport(UIKit)
import UIKit

/// Renders five solid-silhouette stars (full, crisp two-tone half-filled, or muted empty)
/// for a 0-10 Bangumi score.
final class SubjectRatingStarsView: UIView {
    private static let starCount = 5
    private static let starPointSize: CGFloat = 13.5
    private static let starSpacing: CGFloat = 2

    private static let starImage: UIImage? = {
        let config = UIImage.SymbolConfiguration(pointSize: starPointSize, weight: .regular)
        return UIImage(systemName: "star.fill", withConfiguration: config)
    }()

    private let stackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .center
        stack.distribution = .equalSpacing
        stack.spacing = SubjectRatingStarsView.starSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private var starItems: [StarItemView] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
        configure(score: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Updates star states for a 0-10 score (rounded to the nearest half-star on a 5-star scale).
    func configure(score: Double?) {
        let halfSteps: Int
        if let score, score > 0 {
            let clamped = min(max(score, 0), 10)
            halfSteps = Int(clamped.rounded())
        } else {
            halfSteps = 0
        }

        for index in 0..<Self.starCount {
            let starThreshold = (index + 1) * 2
            let fillFraction: CGFloat
            if halfSteps >= starThreshold {
                fillFraction = 1
            } else if halfSteps == starThreshold - 1 {
                fillFraction = 0.5
            } else {
                fillFraction = 0
            }
            starItems[index].setFillFraction(fillFraction)
        }
    }

    private func setupViews() {
        isAccessibilityElement = false
        addSubview(stackView)

        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: topAnchor),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        for _ in 0..<Self.starCount {
            let item = StarItemView(image: Self.starImage)
            starItems.append(item)
            stackView.addArrangedSubview(item)
        }
    }
}

/// Single star view supporting 0, 0.5, or 1.0 solid fill without an outline around the unfilled half.
private final class StarItemView: UIView {
    private let baseImageView: UIImageView
    private let clipView: UIView = {
        let view = UIView()
        view.clipsToBounds = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()
    private let fillImageView: UIImageView
    private var clipWidthConstraint: NSLayoutConstraint?

    init(image: UIImage?) {
        baseImageView = UIImageView(image: image)
        baseImageView.tintColor = .systemGray4
        baseImageView.contentMode = .scaleAspectFit
        baseImageView.translatesAutoresizingMaskIntoConstraints = false

        fillImageView = UIImageView(image: image)
        fillImageView.tintColor = .tintColor
        fillImageView.contentMode = .scaleAspectFit
        fillImageView.translatesAutoresizingMaskIntoConstraints = false

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        addSubview(baseImageView)
        addSubview(clipView)
        clipView.addSubview(fillImageView)

        let widthConstraint = clipView.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 1)
        clipWidthConstraint = widthConstraint

        NSLayoutConstraint.activate([
            baseImageView.topAnchor.constraint(equalTo: topAnchor),
            baseImageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            baseImageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            baseImageView.bottomAnchor.constraint(equalTo: bottomAnchor),

            clipView.topAnchor.constraint(equalTo: topAnchor),
            clipView.leadingAnchor.constraint(equalTo: leadingAnchor),
            clipView.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthConstraint,

            fillImageView.topAnchor.constraint(equalTo: baseImageView.topAnchor),
            fillImageView.leadingAnchor.constraint(equalTo: baseImageView.leadingAnchor),
            fillImageView.widthAnchor.constraint(equalTo: baseImageView.widthAnchor),
            fillImageView.heightAnchor.constraint(equalTo: baseImageView.heightAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setFillFraction(_ fraction: CGFloat) {
        guard fraction > 0 else {
            clipView.isHidden = true
            return
        }
        let clamped = min(fraction, 1)
        clipView.isHidden = false
        clipWidthConstraint?.isActive = false
        let updated = clipView.widthAnchor.constraint(equalTo: widthAnchor, multiplier: clamped)
        updated.isActive = true
        clipWidthConstraint = updated
    }
}
#endif
