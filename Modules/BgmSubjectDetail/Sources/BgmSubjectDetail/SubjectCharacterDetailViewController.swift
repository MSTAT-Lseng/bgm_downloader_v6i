// BgmSubjectDetail
// Sheet view controller displaying portrait, metadata, voice actors, and summary for a character.

#if canImport(UIKit)
import UIKit

/// Half-sheet detail view controller for a single `SubjectCharacter`.
final class SubjectCharacterDetailViewController: UIViewController {
    private static let horizontalInset: CGFloat = 20
    private static let portraitSize: CGFloat = 84
    private static let actorAvatarSize: CGFloat = 36
    private static let descriptionFont = UIFont.systemFont(ofSize: 15, weight: .regular)
    private static let descriptionLineSpacing: CGFloat = 5

    private let character: SubjectCharacter
    private let imageLoader: SubjectCoverImageLoader
    private var portraitTask: Task<Void, Never>?
    private var actorImageTasks: [Task<Void, Never>] = []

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

    init(character: SubjectCharacter, imageLoader: SubjectCoverImageLoader = .shared) {
        self.character = character
        self.imageLoader = imageLoader
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        portraitTask?.cancel()
        actorImageTasks.forEach { $0.cancel() }
    }

    /// Creates a navigation controller configured as an iOS 15+ half-sheet for presenting this character.
    static func makeSheetNavigationController(
        for character: SubjectCharacter,
        imageLoader: SubjectCoverImageLoader = .shared
    ) -> UINavigationController {
        let detailVC = SubjectCharacterDetailViewController(character: character, imageLoader: imageLoader)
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
        navigationItem.title = "角色详情"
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

        contentStack.addArrangedSubview(makeHeaderBlock())
        contentStack.addArrangedSubview(makeMetadataCard())
        if !character.actors.isEmpty {
            contentStack.addArrangedSubview(makeActorsSection())
        }
        contentStack.addArrangedSubview(makeSummaryBlock())
    }

    private func makeHeaderBlock() -> UIView {
        let avatarView = TopAlignedAvatarImageView(isCircular: false, cornerRadius: 16)
        avatarView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            avatarView.widthAnchor.constraint(equalToConstant: Self.portraitSize),
            avatarView.heightAnchor.constraint(equalToConstant: Self.portraitSize),
        ])

        if let url = character.images?.preferredDetailImageURL {
            let scale = currentDisplayScale
            let targetSize = CGSize(width: 260, height: 260)
            if let cached = imageLoader.cachedImage(for: url, targetSize: targetSize, scale: scale) {
                avatarView.image = cached
            } else {
                portraitTask = Task { @MainActor [weak self, weak avatarView] in
                    guard let self else { return }
                    let image = await self.imageLoader.loadImage(
                        from: url,
                        targetSize: targetSize,
                        scale: scale,
                        priority: .userInitiated
                    )
                    guard !Task.isCancelled, let avatarView else { return }
                    avatarView.image = image
                }
            }
        }

        let nameLabel = UILabel()
        nameLabel.text = character.displayName
        nameLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 0

        let textStack = UIStackView(arrangedSubviews: [nameLabel])
        textStack.axis = .vertical
        textStack.alignment = .leading
        textStack.spacing = 6

        let relation = character.trimmedRelation
        if !relation.isEmpty {
            let relationLabel = UILabel()
            relationLabel.text = relation
            relationLabel.font = .systemFont(ofSize: 14, weight: .medium)
            relationLabel.textColor = .secondaryLabel
            textStack.addArrangedSubview(relationLabel)
        }

        let headerStack = UIStackView(arrangedSubviews: [avatarView, textStack])
        headerStack.axis = .horizontal
        headerStack.alignment = .center
        headerStack.spacing = 14
        return headerStack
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

        let relationText = character.trimmedRelation.isEmpty ? "未知" : character.trimmedRelation
        let actorNames = character.actorDisplayNames
        let actorText = actorNames.isEmpty ? "暂无" : actorNames.joined(separator: "、")

        let rows: [(String, String)] = [
            ("定位", relationText),
            ("类型", character.characterTypeDisplayName),
            ("声优", actorText),
        ]
        for (caption, value) in rows {
            rowsStack.addArrangedSubview(
                SubjectKeyValueRowView(caption: caption, value: value, captionWidth: 52)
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

    private func makeActorsSection() -> UIView {
        let sectionStack = UIStackView()
        sectionStack.axis = .vertical
        sectionStack.spacing = 10

        let header = UILabel()
        header.text = "声优信息"
        header.font = .systemFont(ofSize: 16, weight: .semibold)
        header.textColor = .label
        sectionStack.addArrangedSubview(header)

        let card = UIView()
        if #available(iOS 26.0, *) {
            card.backgroundColor = .tertiarySystemFill
        } else {
            card.backgroundColor = .secondarySystemBackground
        }
        card.layer.cornerRadius = 12
        card.layer.cornerCurve = .continuous

        let listStack = UIStackView()
        listStack.axis = .vertical
        listStack.spacing = 12
        listStack.translatesAutoresizingMaskIntoConstraints = false

        for actor in character.actors {
            listStack.addArrangedSubview(makeActorRow(actor))
        }

        card.addSubview(listStack)
        NSLayoutConstraint.activate([
            listStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            listStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            listStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            listStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
        ])

        sectionStack.addArrangedSubview(card)
        return sectionStack
    }

    private func makeActorRow(_ actor: SubjectCharacterActor) -> UIView {
        let avatarView = TopAlignedAvatarImageView(isCircular: true)
        avatarView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            avatarView.widthAnchor.constraint(equalToConstant: Self.actorAvatarSize),
            avatarView.heightAnchor.constraint(equalToConstant: Self.actorAvatarSize),
        ])

        if let url = actor.images?.preferredAvatarURL {
            let scale = currentDisplayScale
            let targetSize = CGSize(width: Self.actorAvatarSize * 1.5, height: Self.actorAvatarSize * 1.5)
            if let cached = imageLoader.cachedImage(for: url, targetSize: targetSize, scale: scale) {
                avatarView.image = cached
            } else {
                let task = Task { @MainActor [weak self, weak avatarView] in
                    guard let self else { return }
                    let image = await self.imageLoader.loadImage(
                        from: url,
                        targetSize: targetSize,
                        scale: scale,
                        priority: .utility
                    )
                    guard !Task.isCancelled, let avatarView else { return }
                    avatarView.image = image
                }
                actorImageTasks.append(task)
            }
        }

        let trimmedName = actor.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let nameLabel = UILabel()
        nameLabel.text = trimmedName.isEmpty ? "未知声优" : trimmedName
        nameLabel.font = .systemFont(ofSize: 15, weight: .medium)
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 1

        let textStack = UIStackView(arrangedSubviews: [nameLabel])
        textStack.axis = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2

        let trimmedSummary = actor.shortSummary
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSummary.isEmpty {
            let summaryLabel = UILabel()
            summaryLabel.text = trimmedSummary
            summaryLabel.font = .systemFont(ofSize: 13, weight: .regular)
            summaryLabel.textColor = .secondaryLabel
            summaryLabel.numberOfLines = 3
            textStack.addArrangedSubview(summaryLabel)
        }

        let rowStack = UIStackView(arrangedSubviews: [avatarView, textStack])
        rowStack.axis = .horizontal
        rowStack.alignment = .center
        rowStack.spacing = 12
        return rowStack
    }

    private func makeSummaryBlock() -> UIView {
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
        let normalized = character.normalizedSummary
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

    private var currentDisplayScale: CGFloat {
        let scale = traitCollection.displayScale
        return scale > 0 ? scale : UIScreen.main.scale
    }

    @objc
    private func handleCloseTapped() {
        dismiss(animated: true)
    }
}
#endif
