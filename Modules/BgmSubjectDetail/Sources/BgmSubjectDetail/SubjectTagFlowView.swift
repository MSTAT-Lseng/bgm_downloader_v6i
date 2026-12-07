// BgmSubjectDetail
// Self-sizing wrapping flow layout view for outlined subject tag chips.

#if canImport(UIKit)
import UIKit

/// Displays subject tags as outlined rounded chips (`<name> <count>`) wrapping across lines.
final class SubjectTagFlowView: UIView {
    private static let horizontalSpacing: CGFloat = 8
    private static let verticalSpacing: CGFloat = 10
    private static let chipCornerRadius: CGFloat = 10
    private static let chipBorderWidth: CGFloat = 1
    private static let chipHorizontalPadding: CGFloat = 14
    private static let chipVerticalPadding: CGFloat = 9

    private var chipViews: [TagChipView] = []
    private var cachedWidth: CGFloat = 0
    private var cachedHeight: CGFloat = 0

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: cachedHeight)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Replaces the displayed tags with non-empty entries in their provided order.
    func configure(with tags: [SubjectTag]) {
        chipViews.forEach { $0.removeFromSuperview() }
        chipViews.removeAll()

        for tag in tags {
            let trimmed = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let chip = TagChipView(
                name: trimmed,
                count: tag.count,
                cornerRadius: Self.chipCornerRadius,
                borderWidth: Self.chipBorderWidth,
                horizontalPadding: Self.chipHorizontalPadding,
                verticalPadding: Self.chipVerticalPadding
            )
            addSubview(chip)
            chipViews.append(chip)
        }

        cachedWidth = 0
        updateLayout(forWidth: bounds.width)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateLayout(forWidth: bounds.width)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) else {
            return
        }
        chipViews.forEach { $0.updateBorderColor(for: traitCollection) }
    }

    private func updateLayout(forWidth width: CGFloat) {
        guard width > 0 else {
            if cachedHeight != 0 {
                cachedHeight = 0
                invalidateIntrinsicContentSize()
            }
            return
        }

        if abs(width - cachedWidth) < 0.5 {
            return
        }

        guard !chipViews.isEmpty else {
            cachedWidth = width
            if cachedHeight != 0 {
                cachedHeight = 0
                invalidateIntrinsicContentSize()
            }
            return
        }

        var originX: CGFloat = 0
        var originY: CGFloat = 0
        var rowHeight: CGFloat = 0

        for chip in chipViews {
            let preferredSize = chip.preferredSize(maxWidth: width)
            let chipWidth = min(preferredSize.width, width)
            let chipHeight = preferredSize.height

            if originX > 0, originX + chipWidth > width {
                originX = 0
                originY += rowHeight + Self.verticalSpacing
                rowHeight = 0
            }

            chip.frame = CGRect(x: originX, y: originY, width: chipWidth, height: chipHeight)
            originX += chipWidth + Self.horizontalSpacing
            rowHeight = max(rowHeight, chipHeight)
        }

        let totalHeight = ceil(originY + rowHeight)
        cachedWidth = width
        if abs(cachedHeight - totalHeight) > 0.5 {
            cachedHeight = totalHeight
            invalidateIntrinsicContentSize()
        }
    }
}

/// Single outlined tag chip displaying `<name> <count>`.
private final class TagChipView: UIView {
    private let label: UILabel = {
        let label = UILabel()
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private let horizontalPadding: CGFloat
    private let verticalPadding: CGFloat

    init(
        name: String,
        count: Int,
        cornerRadius: CGFloat,
        borderWidth: CGFloat,
        horizontalPadding: CGFloat,
        verticalPadding: CGFloat
    ) {
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
        super.init(frame: .zero)

        backgroundColor = .clear
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        layer.borderWidth = borderWidth
        updateBorderColor(for: traitCollection)

        let text = NSMutableAttributedString(
            string: name,
            attributes: [
                .font: UIFont.systemFont(ofSize: 14, weight: .regular),
                .foregroundColor: UIColor.label,
            ]
        )
        if count > 0 {
            text.append(
                NSAttributedString(
                    string: " \(count)",
                    attributes: [
                        .font: UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .medium),
                        .foregroundColor: UIColor.tintColor,
                    ]
                )
            )
        }
        label.attributedText = text
        isAccessibilityElement = true
        accessibilityLabel = count > 0 ? "\(name)，\(count)人标记" : name

        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: verticalPadding),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontalPadding),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontalPadding),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -verticalPadding),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func preferredSize(maxWidth: CGFloat) -> CGSize {
        let availableTextWidth = max(maxWidth - horizontalPadding * 2, 0)
        let textSize = label.sizeThatFits(
            CGSize(width: availableTextWidth, height: .greatestFiniteMagnitude)
        )
        return CGSize(
            width: ceil(textSize.width) + horizontalPadding * 2,
            height: ceil(textSize.height) + verticalPadding * 2
        )
    }

    func updateBorderColor(for traitCollection: UITraitCollection) {
        layer.borderColor = UIColor.separator.resolvedColor(with: traitCollection).cgColor
    }
}
#endif
