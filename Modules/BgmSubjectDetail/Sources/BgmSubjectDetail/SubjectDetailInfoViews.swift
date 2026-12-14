// BgmSubjectDetail
// Section views for the episode-info, Wiki and statistics tabs.

#if canImport(UIKit)
import UIKit

/// Vertical section container with a consistent header, used across detail tabs.
class SubjectDetailSectionView: UIView {
    let contentStack: UIStackView = {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    init(title: String) {
        super.init(frame: .zero)
        let header = UILabel()
        header.text = title
        header.font = .systemFont(ofSize: 19, weight: .medium)
        header.textColor = .label
        contentStack.addArrangedSubview(header)
        addSubview(contentStack)
        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: topAnchor),
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

// MARK: - Rows

/// Caption/value row whose value wraps onto multiple lines.
final class SubjectKeyValueRowView: UIView {
    init(caption: String, value: String, captionWidth: CGFloat = 76) {
        super.init(frame: .zero)

        let captionLabel = UILabel()
        captionLabel.text = caption
        captionLabel.font = .systemFont(ofSize: 14, weight: .medium)
        captionLabel.textColor = .secondaryLabel
        captionLabel.numberOfLines = 1
        captionLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        captionLabel.translatesAutoresizingMaskIntoConstraints = false

        let valueLabel = UILabel()
        valueLabel.text = value
        valueLabel.font = .systemFont(ofSize: 14, weight: .regular)
        valueLabel.textColor = .label
        valueLabel.numberOfLines = 0
        valueLabel.translatesAutoresizingMaskIntoConstraints = false

        isAccessibilityElement = true
        accessibilityLabel = "\(caption)：\(value)"

        addSubview(captionLabel)
        addSubview(valueLabel)
        NSLayoutConstraint.activate([
            captionLabel.topAnchor.constraint(equalTo: topAnchor),
            captionLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            captionLabel.widthAnchor.constraint(equalToConstant: captionWidth),
            captionLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),

            valueLabel.topAnchor.constraint(equalTo: topAnchor),
            valueLabel.leadingAnchor.constraint(equalTo: captionLabel.trailingAnchor, constant: 12),
            valueLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            valueLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Caption / proportional bar / count row for rating and collection statistics.
final class SubjectCountRowView: UIView {
    private let barContainer = UIView()
    private let barFill = UIView()
    private var fillWidthConstraint: NSLayoutConstraint?

    init(caption: String, count: Int, maxCount: Int) {
        super.init(frame: .zero)

        let captionLabel = UILabel()
        captionLabel.text = caption
        captionLabel.font = .systemFont(ofSize: 13, weight: .regular)
        captionLabel.textColor = .secondaryLabel
        captionLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        captionLabel.translatesAutoresizingMaskIntoConstraints = false

        let countLabel = UILabel()
        countLabel.text = "\(count)"
        countLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        countLabel.textColor = .label
        countLabel.textAlignment = .right
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        barContainer.layer.cornerRadius = 3
        barContainer.clipsToBounds = true
        barContainer.translatesAutoresizingMaskIntoConstraints = false
        barFill.translatesAutoresizingMaskIntoConstraints = false
        barContainer.addSubview(barFill)
        NSLayoutConstraint.activate([
            barFill.topAnchor.constraint(equalTo: barContainer.topAnchor),
            barFill.leadingAnchor.constraint(equalTo: barContainer.leadingAnchor),
            barFill.bottomAnchor.constraint(equalTo: barContainer.bottomAnchor),
        ])
        let ratio = maxCount > 0 ? min(max(Double(count) / Double(maxCount), 0), 1) : 0
        setFillRatio(CGFloat(ratio))
        applyColors()

        isAccessibilityElement = true
        accessibilityLabel = "\(caption)，\(count)"

        addSubview(captionLabel)
        addSubview(barContainer)
        addSubview(countLabel)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),

            captionLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            captionLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            captionLabel.widthAnchor.constraint(equalToConstant: 44),

            barContainer.leadingAnchor.constraint(equalTo: captionLabel.trailingAnchor, constant: 10),
            barContainer.trailingAnchor.constraint(equalTo: countLabel.leadingAnchor, constant: -10),
            barContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            barContainer.heightAnchor.constraint(equalToConstant: 6),

            countLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            countLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            countLabel.widthAnchor.constraint(equalToConstant: 52),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) else { return }
        applyColors()
    }

    private func setFillRatio(_ ratio: CGFloat) {
        fillWidthConstraint?.isActive = false
        let constraint = barFill.widthAnchor.constraint(equalTo: barContainer.widthAnchor, multiplier: ratio)
        constraint.isActive = true
        fillWidthConstraint = constraint
    }

    private func applyColors() {
        barContainer.backgroundColor = .tertiarySystemFill
        barFill.backgroundColor = .tintColor
    }
}

private func makeRowsStack(spacing: CGFloat) -> UIStackView {
    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = spacing
    return stack
}

// MARK: - Sections

/// Episode information shown in the overview tab.
final class SubjectEpisodeInfoView: SubjectDetailSectionView {
    private let rowsStack = makeRowsStack(spacing: 12)

    init() {
        super.init(title: "剧集信息")
        contentStack.addArrangedSubview(rowsStack)
        configure(with: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with detail: SubjectDetail?) {
        rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let detail else {
            rowsStack.isHidden = true
            return
        }

        let rows: [(String, String)] = [
            ("话数", "\(detail.eps)"),
            ("收录集数", "\(detail.totalEpisodes)"),
            ("卷数", "\(detail.volumes)"),
        ]
        for (caption, value) in rows {
            rowsStack.addArrangedSubview(SubjectKeyValueRowView(caption: caption, value: value))
        }
        rowsStack.isHidden = rows.isEmpty
    }
}

/// Wiki infobox rendered as key/value rows in the Wiki tab.
final class SubjectWikiInfoView: SubjectDetailSectionView {
    private let rowsStack = makeRowsStack(spacing: 12)
    private let emptyLabel: UILabel = {
        let label = UILabel()
        label.text = "暂无 Wiki 信息"
        label.font = .systemFont(ofSize: 14)
        label.textColor = .secondaryLabel
        return label
    }()

    init() {
        super.init(title: "Wiki 信息")
        contentStack.addArrangedSubview(rowsStack)
        contentStack.addArrangedSubview(emptyLabel)
        configure(with: [])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with infobox: [SubjectInfoboxEntry]) {
        rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        for entry in infobox {
            let key = entry.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            let value = Self.displayValue(for: entry.value)
            guard !value.isEmpty else { continue }
            rowsStack.addArrangedSubview(SubjectKeyValueRowView(caption: key, value: value))
        }

        let isEmpty = rowsStack.arrangedSubviews.isEmpty
        rowsStack.isHidden = isEmpty
        emptyLabel.isHidden = !isEmpty
    }

    private static func displayValue(for value: SubjectInfoboxValue) -> String {
        switch value {
        case .string(let string):
            return string.trimmingCharacters(in: .whitespacesAndNewlines)
        case .keyValues(let items):
            return items.compactMap { item in
                let key = item.key.trimmingCharacters(in: .whitespacesAndNewlines)
                let text = item.value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                return key.isEmpty ? text : "\(key)：\(text)"
            }
            .joined(separator: "、")
        case .values(let items):
            return items.compactMap { item in
                let text = item.value.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            }
            .joined(separator: "、")
        }
    }
}

/// A single vertical bar (score 1–10) in the rating distribution chart.
private final class SubjectRatingBarView: UIView {
    private static let maxBarHeight: CGFloat = 120
    private static let barWidth: CGFloat = 22

    private let barContainer = UIView()
    private let barFill = UIView()
    private let countLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()
    private let scoreLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 12, weight: .regular)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    init(score: Int, count: Int, maxCount: Int) {
        super.init(frame: .zero)
        countLabel.text = "\(count)"
        scoreLabel.text = "\(score)"

        barContainer.backgroundColor = .tertiarySystemFill
        barContainer.layer.cornerRadius = 6
        barContainer.clipsToBounds = true
        barContainer.translatesAutoresizingMaskIntoConstraints = false

        barFill.backgroundColor = .systemYellow
        barFill.translatesAutoresizingMaskIntoConstraints = false
        barContainer.addSubview(barFill)

        NSLayoutConstraint.activate([
            barFill.leadingAnchor.constraint(equalTo: barContainer.leadingAnchor),
            barFill.trailingAnchor.constraint(equalTo: barContainer.trailingAnchor),
            barFill.bottomAnchor.constraint(equalTo: barContainer.bottomAnchor),
        ])
        let ratio = maxCount > 0 ? min(max(Double(count) / Double(maxCount), 0), 1) : 0
        barFill.heightAnchor
            .constraint(equalTo: barContainer.heightAnchor, multiplier: CGFloat(ratio))
            .isActive = true

        isAccessibilityElement = true
        accessibilityLabel = "\(score) 分，\(count) 人"

        addSubview(barContainer)
        addSubview(countLabel)
        addSubview(scoreLabel)
        NSLayoutConstraint.activate([
            scoreLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
            scoreLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            scoreLabel.trailingAnchor.constraint(equalTo: trailingAnchor),

            // Leave room above the track for the count label when the bar is full.
            barContainer.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            barContainer.bottomAnchor.constraint(equalTo: scoreLabel.topAnchor, constant: -6),
            barContainer.centerXAnchor.constraint(equalTo: centerXAnchor),
            barContainer.widthAnchor.constraint(equalToConstant: Self.barWidth),

            countLabel.centerXAnchor.constraint(equalTo: barContainer.centerXAnchor),
            countLabel.bottomAnchor.constraint(equalTo: barFill.topAnchor, constant: -4),
            countLabel.widthAnchor.constraint(equalToConstant: 34),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: Self.barWidth, height: 18 + Self.maxBarHeight + 6 + 15)
    }
}

/// Rating distribution rendered as a vertical bar chart with yellow bars.
final class SubjectRatingDistributionView: SubjectDetailSectionView {
    private let chartStack: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .bottom
        stack.distribution = .equalSpacing
        stack.spacing = 6
        return stack
    }()
    private let summaryLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 13, weight: .regular)
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        return label
    }()

    init() {
        super.init(title: "评分分布")
        contentStack.addArrangedSubview(chartStack)
        contentStack.addArrangedSubview(summaryLabel)
        configure(with: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with rating: SubjectRating?) {
        chartStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let rating else {
            chartStack.isHidden = true
            summaryLabel.isHidden = true
            return
        }

        let maxCount = (1...10).compactMap { rating.count[String($0)] }.max() ?? 0
        for score in 1...10 {
            let count = rating.count[String(score)] ?? 0
            chartStack.addArrangedSubview(SubjectRatingBarView(score: score, count: count, maxCount: maxCount))
        }

        chartStack.isHidden = false
        summaryLabel.isHidden = false
        let rankText = rating.rank > 0 ? " · 排名 #\(rating.rank)" : ""
        summaryLabel.text = "共 \(rating.total) 人评分\(rankText)"
    }
}

/// Site-wide collection counts shown in the statistics tab.
final class SubjectCollectionStatsView: SubjectDetailSectionView {
    private let rowsStack = makeRowsStack(spacing: 10)
    private let noteLabel: UILabel = {
        let label = UILabel()
        label.text = "来自 Bangumi 的全站统计"
        label.font = .systemFont(ofSize: 12, weight: .regular)
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        return label
    }()

    init() {
        super.init(title: "收藏统计")
        contentStack.addArrangedSubview(rowsStack)
        contentStack.addArrangedSubview(noteLabel)
        configure(with: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with collection: SubjectCollection?) {
        rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let collection else {
            rowsStack.isHidden = true
            noteLabel.isHidden = true
            return
        }

        let rows: [(String, Int)] = [
            ("想看", collection.wish),
            ("看过", collection.collect),
            ("在看", collection.doing),
            ("搁置", collection.onHold),
            ("弃坑", collection.dropped),
        ]
        let maxCount = rows.map { $0.1 }.max() ?? 0
        for (caption, count) in rows {
            rowsStack.addArrangedSubview(
                SubjectCountRowView(caption: caption, count: count, maxCount: maxCount)
            )
        }

        rowsStack.isHidden = false
        noteLabel.isHidden = false
    }
}
#endif
