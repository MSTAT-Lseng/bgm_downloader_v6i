// BgmSubjectDetail
// Sheet view controller displaying full metadata and description for a single episode.

#if canImport(UIKit)
import UIKit

/// Half-sheet detail view controller for a single `SubjectEpisode`.
final class SubjectEpisodeDetailViewController: UIViewController {
    private static let horizontalInset: CGFloat = 20
    private static let descriptionFont = UIFont.systemFont(ofSize: 15, weight: .regular)
    private static let descriptionLineSpacing: CGFloat = 5

    private let episode: SubjectEpisode

    private let scrollView: UIScrollView = {
        let view = UIScrollView()
        view.alwaysBounceVertical = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let contentStack: UIStackView = {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    init(episode: SubjectEpisode) {
        self.episode = episode
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Creates a navigation controller configured as an iOS 15+ half-sheet for presenting this episode.
    static func makeSheetNavigationController(for episode: SubjectEpisode) -> UINavigationController {
        let detailVC = SubjectEpisodeDetailViewController(episode: episode)
        let nav = UINavigationController(rootViewController: detailVC)
        nav.modalPresentationStyle = .pageSheet
        if #available(iOS 26.0, *) {
            nav.view.backgroundColor = .clear
        }
        if let sheet = nav.sheetPresentationController {
            let mediumDetent = UISheetPresentationController.Detent.medium()
            let largeDetent = UISheetPresentationController.Detent.large()
            if #available(iOS 26.1, *) {
                mediumDetent.backgroundEffect = nil
                largeDetent.backgroundEffect = UIColorEffect(color: .systemBackground)
            }
            sheet.detents = [mediumDetent, largeDetent]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
        }
        return nav
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if #available(iOS 26.0, *) {
            view.backgroundColor = .clear
            scrollView.backgroundColor = .clear
        } else {
            view.backgroundColor = .systemBackground
        }
        configureNavigationBar()
        setupViews()
    }

    private func configureNavigationBar() {
        navigationItem.title = episode.episodeLabel
        navigationItem.largeTitleDisplayMode = .never
        if #available(iOS 26.0, *) {
            let transparentAppearance = UINavigationBarAppearance()
            transparentAppearance.configureWithTransparentBackground()
            let standardAppearance = UINavigationBarAppearance()
            standardAppearance.configureWithDefaultBackground()
            navigationItem.scrollEdgeAppearance = transparentAppearance
            navigationItem.standardAppearance = standardAppearance
            navigationItem.compactAppearance = standardAppearance
        }
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(handleCloseTapped)
        )
    }

    private func setupViews() {
        view.addSubview(scrollView)
        scrollView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStack.topAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.topAnchor,
                constant: 12
            ),
            contentStack.leadingAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.leadingAnchor,
                constant: Self.horizontalInset
            ),
            contentStack.trailingAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.trailingAnchor,
                constant: -Self.horizontalInset
            ),
            contentStack.bottomAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.bottomAnchor,
                constant: -24
            ),
            contentStack.widthAnchor.constraint(
                equalTo: scrollView.frameLayoutGuide.widthAnchor,
                constant: -(Self.horizontalInset * 2)
            ),
        ])

        contentStack.addArrangedSubview(makeTitleBlock())
        contentStack.addArrangedSubview(makeMetadataCard())
        contentStack.addArrangedSubview(makeDescriptionBlock())
    }

    private func makeTitleBlock() -> UIView {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 6

        let displayTitle = episode.displayTitle
        let primaryLabel = UILabel()
        primaryLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        primaryLabel.numberOfLines = 0
        if displayTitle.isEmpty {
            primaryLabel.text = "未命名剧集"
            primaryLabel.textColor = .secondaryLabel
        } else {
            primaryLabel.text = displayTitle
            primaryLabel.textColor = .label
        }
        stack.addArrangedSubview(primaryLabel)

        if let originalTitle = episode.distinctOriginalTitle {
            let originalLabel = UILabel()
            originalLabel.text = originalTitle
            originalLabel.font = .systemFont(ofSize: 15, weight: .regular)
            originalLabel.textColor = .secondaryLabel
            originalLabel.numberOfLines = 0
            stack.addArrangedSubview(originalLabel)
        }

        return stack
    }

    private func makeMetadataCard() -> UIView {
        let card = UIView()
        if #available(iOS 26.0, *) {
            card.backgroundColor = .tertiarySystemFill
        } else {
            card.backgroundColor = .secondarySystemBackground
        }
        card.layer.cornerRadius = 12
        card.layer.cornerCurve = .continuous

        let rowsStack = UIStackView()
        rowsStack.axis = .vertical
        rowsStack.spacing = 10
        rowsStack.translatesAutoresizingMaskIntoConstraints = false

        let typeText = episode.episodeType?.fullTitle ?? "其他"
        let trimmedAirdate = episode.airdate.trimmingCharacters(in: .whitespacesAndNewlines)
        let airdateText = trimmedAirdate.isEmpty ? "未知" : trimmedAirdate
        let durationText = episode.formattedDuration ?? "未知"

        let rows: [(String, String)] = [
            ("类型", typeText),
            ("放送日期", airdateText),
            ("时长", durationText),
        ]
        for (caption, value) in rows {
            rowsStack.addArrangedSubview(
                SubjectKeyValueRowView(caption: caption, value: value, captionWidth: 68)
            )
        }

        card.addSubview(rowsStack)
        NSLayoutConstraint.activate([
            rowsStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            rowsStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            rowsStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            rowsStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
        ])
        return card
    }

    private func makeDescriptionBlock() -> UIView {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 10

        let header = UILabel()
        header.text = "简介"
        header.font = .systemFont(ofSize: 16, weight: .semibold)
        header.textColor = .label
        stack.addArrangedSubview(header)

        let bodyLabel = UILabel()
        bodyLabel.numberOfLines = 0
        let normalized = episode.normalizedDescription
        if normalized.isEmpty {
            bodyLabel.text = "暂无简介"
            bodyLabel.font = Self.descriptionFont
            bodyLabel.textColor = .secondaryLabel
        } else {
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineSpacing = Self.descriptionLineSpacing
            bodyLabel.attributedText = NSAttributedString(
                string: normalized,
                attributes: [
                    .font: Self.descriptionFont,
                    .foregroundColor: UIColor.label,
                    .paragraphStyle: paragraphStyle,
                ]
            )
        }
        stack.addArrangedSubview(bodyLabel)

        return stack
    }

    @objc
    private func handleCloseTapped() {
        dismiss(animated: true)
    }
}
#endif
