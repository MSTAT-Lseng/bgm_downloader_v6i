// BgmFavorite
// Modal sheet editor for adding, updating, or removing a subject favorite.

#if canImport(UIKit)
import UIKit

/// Sheet view controller allowing the user to pick a collection status,
/// optional personal rating (1–10), optional comment, or remove an existing favorite.
public final class FavoriteEditorViewController: UIViewController {
    private static let horizontalInset: CGFloat = 16
    private static let sectionSpacing: CGFloat = 20

    private let subjectID: Int
    private let subjectTitle: String?
    private let existingEntry: FavoriteEntry?
    private let store: FavoriteStore
    private let onDidSave: ((FavoriteEntry) -> Void)?
    private let onDidRemove: (() -> Void)?

    private var selectedStatus: FavoriteStatus
    private var selectedRating: Int?
    private var isSubmitting = false
    private var submitTask: Task<Void, Never>?

    private var statusButtons: [FavoriteStatus: UIButton] = [:]
    private var ratingButtons: [Int: UIButton] = [:]

    private let scrollView: UIScrollView = {
        let view = UIScrollView()
        view.alwaysBounceVertical = true
        view.keyboardDismissMode = .interactive
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let contentStackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = FavoriteEditorViewController.sectionSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private let subjectTitleLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 15, weight: .medium)
        label.textColor = .secondaryLabel
        label.numberOfLines = 2
        label.lineBreakMode = .byTruncatingTail
        return label
    }()

    private let ratingValueLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        label.textColor = .secondaryLabel
        label.setContentHuggingPriority(.required, for: .horizontal)
        return label
    }()

    private lazy var clearRatingButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 0)
        var attributes = AttributeContainer()
        attributes.font = UIFont.systemFont(ofSize: 13.5, weight: .regular)
        config.attributedTitle = AttributedString("清除", attributes: attributes)
        let button = UIButton(configuration: config)
        button.addTarget(self, action: #selector(handleClearRatingTapped), for: .touchUpInside)
        button.isHidden = true
        return button
    }()

    private let commentContainerView: UIView = {
        let container = UIView()
        if #available(iOS 26.0, *) {
            container.backgroundColor = .tertiarySystemFill
        } else {
            container.backgroundColor = .secondarySystemBackground
        }
        container.layer.cornerRadius = 10
        container.layer.cornerCurve = .continuous
        container.layer.borderWidth = 1.0 / UIScreen.main.scale
        container.layer.borderColor = UIColor.separator.cgColor
        container.translatesAutoresizingMaskIntoConstraints = false
        return container
    }()

    private lazy var commentTextView: UITextView = {
        let view = UITextView()
        view.font = .systemFont(ofSize: 15)
        view.textColor = .label
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        view.delegate = self
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let commentPlaceholderLabel: UILabel = {
        let label = UILabel()
        label.text = "添加简评（可选）"
        label.font = .systemFont(ofSize: 15)
        label.textColor = .placeholderText
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private lazy var removeButton: UIButton = {
        var config = UIButton.Configuration.tinted()
        config.cornerStyle = .large
        config.baseForegroundColor = .systemRed
        config.baseBackgroundColor = .systemRed
        config.image = UIImage(
            systemName: "trash",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        )
        config.imagePadding = 6
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        var attributes = AttributeContainer()
        attributes.font = UIFont.systemFont(ofSize: 15, weight: .medium)
        config.attributedTitle = AttributedString("取消收藏", attributes: attributes)

        let button = UIButton(configuration: config)
        button.addTarget(self, action: #selector(handleRemoveTapped), for: .touchUpInside)
        return button
    }()

    private lazy var cancelBarButtonItem = UIBarButtonItem(
        title: "取消",
        style: .plain,
        target: self,
        action: #selector(handleCancelTapped)
    )

    private lazy var saveBarButtonItem = UIBarButtonItem(
        title: "保存",
        style: .done,
        target: self,
        action: #selector(handleSaveTapped)
    )

    public init(
        subjectID: Int,
        subjectTitle: String? = nil,
        existingEntry: FavoriteEntry? = nil,
        store: FavoriteStore = FavoriteStore(),
        onDidSave: ((FavoriteEntry) -> Void)? = nil,
        onDidRemove: (() -> Void)? = nil
    ) {
        self.subjectID = subjectID
        self.subjectTitle = subjectTitle
        self.existingEntry = existingEntry
        self.store = store
        self.onDidSave = onDidSave
        self.onDidRemove = onDidRemove
        self.selectedStatus = existingEntry?.status ?? .wish
        self.selectedRating = existingEntry?.rating
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        submitTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        if #available(iOS 26.0, *) {
            view.backgroundColor = .clear
            scrollView.backgroundColor = .clear
        } else {
            view.backgroundColor = .systemBackground
        }
        configureNavigationBar()
        setupViews()
        populateInitialValues()
        observeKeyboardNotifications()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) else {
            return
        }
        commentContainerView.layer.borderColor = UIColor.separator.resolvedColor(with: traitCollection).cgColor
    }

    // MARK: - Setup

    private func configureNavigationBar() {
        title = existingEntry == nil ? "收藏番剧" : "编辑收藏"
        if #available(iOS 26.0, *) {
            let transparentAppearance = UINavigationBarAppearance()
            transparentAppearance.configureWithTransparentBackground()
            let standardAppearance = UINavigationBarAppearance()
            standardAppearance.configureWithDefaultBackground()
            navigationItem.scrollEdgeAppearance = transparentAppearance
            navigationItem.standardAppearance = standardAppearance
            navigationItem.compactAppearance = standardAppearance
        }
        navigationItem.leftBarButtonItem = cancelBarButtonItem
        navigationItem.rightBarButtonItem = saveBarButtonItem
    }

    private func setupViews() {
        view.addSubview(scrollView)
        scrollView.addSubview(contentStackView)

        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleBackgroundTapped))
        tapGesture.cancelsTouchesInView = false
        scrollView.addGestureRecognizer(tapGesture)

        if let trimmedTitle = subjectTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedTitle.isEmpty {
            subjectTitleLabel.text = trimmedTitle
            contentStackView.addArrangedSubview(subjectTitleLabel)
        }

        contentStackView.addArrangedSubview(makeStatusSection())
        contentStackView.addArrangedSubview(makeRatingSection())
        contentStackView.addArrangedSubview(makeCommentSection())

        if existingEntry != nil {
            contentStackView.addArrangedSubview(removeButton)
        }

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStackView.topAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.topAnchor,
                constant: 16
            ),
            contentStackView.leadingAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.leadingAnchor,
                constant: Self.horizontalInset
            ),
            contentStackView.trailingAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.trailingAnchor,
                constant: -Self.horizontalInset
            ),
            contentStackView.bottomAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.bottomAnchor,
                constant: -24
            ),
            contentStackView.widthAnchor.constraint(
                equalTo: scrollView.frameLayoutGuide.widthAnchor,
                constant: -Self.horizontalInset * 2
            ),
        ])
    }

    private func makeStatusSection() -> UIStackView {
        let header = makeSectionHeaderLabel(text: "收藏状态")
        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .fill
        row.distribution = .fillEqually
        row.spacing = 6

        for (index, status) in FavoriteStatus.allCases.enumerated() {
            let button = UIButton(configuration: .filled())
            button.tag = index
            button.addTarget(self, action: #selector(handleStatusTapped(_:)), for: .touchUpInside)
            button.heightAnchor.constraint(equalToConstant: 38).isActive = true
            statusButtons[status] = button
            row.addArrangedSubview(button)
        }

        let section = UIStackView(arrangedSubviews: [header, row])
        section.axis = .vertical
        section.spacing = 10
        return section
    }

    private func makeRatingSection() -> UIStackView {
        let headerLabel = makeSectionHeaderLabel(text: "个人评分")
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let headerRow = UIStackView(arrangedSubviews: [headerLabel, spacer, ratingValueLabel, clearRatingButton])
        headerRow.axis = .horizontal
        headerRow.alignment = .center
        headerRow.spacing = 8

        let firstRow = makeRatingRow(range: 1...5)
        let secondRow = makeRatingRow(range: 6...10)

        let grid = UIStackView(arrangedSubviews: [firstRow, secondRow])
        grid.axis = .vertical
        grid.spacing = 8

        let section = UIStackView(arrangedSubviews: [headerRow, grid])
        section.axis = .vertical
        section.spacing = 10
        return section
    }

    private func makeRatingRow(range: ClosedRange<Int>) -> UIStackView {
        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .fill
        row.distribution = .fillEqually
        row.spacing = 8

        for score in range {
            let button = UIButton(configuration: .filled())
            button.tag = score
            button.addTarget(self, action: #selector(handleRatingTapped(_:)), for: .touchUpInside)
            button.heightAnchor.constraint(equalToConstant: 38).isActive = true
            ratingButtons[score] = button
            row.addArrangedSubview(button)
        }

        return row
    }

    private func makeCommentSection() -> UIStackView {
        let header = makeSectionHeaderLabel(text: "简评")

        let container = commentContainerView
        container.addSubview(commentTextView)
        container.addSubview(commentPlaceholderLabel)

        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 108),

            commentTextView.topAnchor.constraint(equalTo: container.topAnchor),
            commentTextView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            commentTextView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            commentTextView.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            commentPlaceholderLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            commentPlaceholderLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 15),
            commentPlaceholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -15),
        ])

        let section = UIStackView(arrangedSubviews: [header, container])
        section.axis = .vertical
        section.spacing = 10
        return section
    }

    private func makeSectionHeaderLabel(text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.textColor = .label
        return label
    }

    private func populateInitialValues() {
        commentTextView.text = existingEntry?.comment ?? ""
        updateCommentPlaceholderVisibility()
        updateStatusButtonStyles()
        updateRatingButtonStyles()
    }

    // MARK: - UI State Updates

    private func updateStatusButtonStyles() {
        for status in FavoriteStatus.allCases {
            guard let button = statusButtons[status] else { continue }
            let isSelected = status == selectedStatus

            var config = UIButton.Configuration.filled()
            config.cornerStyle = .medium
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4)
            config.baseBackgroundColor = isSelected ? status.accentColor : .secondarySystemFill
            config.baseForegroundColor = isSelected ? .white : .label

            var attributes = AttributeContainer()
            attributes.font = UIFont.systemFont(ofSize: 13.5, weight: isSelected ? .semibold : .regular)
            config.attributedTitle = AttributedString(status.displayName, attributes: attributes)

            button.configuration = config
            button.accessibilityTraits = isSelected ? [.button, .selected] : [.button]
        }
    }

    private func updateRatingButtonStyles() {
        if let selectedRating {
            ratingValueLabel.text = "★ \(selectedRating) / 10"
            ratingValueLabel.textColor = .systemOrange
            clearRatingButton.isHidden = false
        } else {
            ratingValueLabel.text = "未评分"
            ratingValueLabel.textColor = .secondaryLabel
            clearRatingButton.isHidden = true
        }

        for score in 1...10 {
            guard let button = ratingButtons[score] else { continue }
            let isSelected = score == selectedRating

            var config = UIButton.Configuration.filled()
            config.cornerStyle = .medium
            config.contentInsets = .zero
            config.baseBackgroundColor = isSelected ? .systemOrange : .secondarySystemFill
            config.baseForegroundColor = isSelected ? .white : .label

            var attributes = AttributeContainer()
            attributes.font = UIFont.monospacedDigitSystemFont(
                ofSize: 14,
                weight: isSelected ? .semibold : .regular
            )
            config.attributedTitle = AttributedString("\(score)", attributes: attributes)

            button.configuration = config
            button.accessibilityTraits = isSelected ? [.button, .selected] : [.button]
        }
    }

    private func updateCommentPlaceholderVisibility() {
        commentPlaceholderLabel.isHidden = !(commentTextView.text ?? "").isEmpty
    }

    private func setSubmitting(_ submitting: Bool) {
        isSubmitting = submitting
        saveBarButtonItem.isEnabled = !submitting
        cancelBarButtonItem.isEnabled = !submitting
        removeButton.isEnabled = !submitting
    }

    private func presentError(_ error: Error) {
        let message = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let alert = UIAlertController(
            title: "操作失败",
            message: message.isEmpty ? "请稍后重试" : message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }

    // MARK: - Actions

    @objc
    private func handleBackgroundTapped() {
        view.endEditing(true)
    }

    @objc
    private func handleStatusTapped(_ sender: UIButton) {
        let allStatuses = FavoriteStatus.allCases
        guard sender.tag >= 0, sender.tag < allStatuses.count else { return }
        selectedStatus = allStatuses[sender.tag]
        updateStatusButtonStyles()
    }

    @objc
    private func handleRatingTapped(_ sender: UIButton) {
        let score = sender.tag
        guard (1...10).contains(score) else { return }
        selectedRating = (selectedRating == score) ? nil : score
        updateRatingButtonStyles()
    }

    @objc
    private func handleClearRatingTapped() {
        selectedRating = nil
        updateRatingButtonStyles()
    }

    @objc
    private func handleCancelTapped() {
        dismiss(animated: true)
    }

    @objc
    private func handleSaveTapped() {
        guard !isSubmitting else { return }
        view.endEditing(true)
        setSubmitting(true)

        let targetID = subjectID
        let status = selectedStatus
        let rating = selectedRating
        let trimmedComment = (commentTextView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let comment: String? = trimmedComment.isEmpty ? nil : trimmedComment

        submitTask?.cancel()
        submitTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let saved = try await self.store.addOrUpdateFavorite(
                    subjectID: targetID,
                    status: status,
                    rating: rating,
                    comment: comment
                )
                guard !Task.isCancelled else { return }
                self.setSubmitting(false)
                self.onDidSave?(saved)
                self.dismiss(animated: true)
            } catch {
                guard !Task.isCancelled else { return }
                BgmFavorite.logger.e("Failed to save favorite for subject \(targetID)", error: error)
                self.setSubmitting(false)
                self.presentError(error)
            }
        }
    }

    @objc
    private func handleRemoveTapped() {
        guard !isSubmitting else { return }
        view.endEditing(true)
        setSubmitting(true)

        let targetID = subjectID
        submitTask?.cancel()
        submitTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await self.store.removeFavorite(subjectID: targetID)
                guard !Task.isCancelled else { return }
                self.setSubmitting(false)
                self.onDidRemove?()
                self.dismiss(animated: true)
            } catch {
                guard !Task.isCancelled else { return }
                BgmFavorite.logger.e("Failed to remove favorite for subject \(targetID)", error: error)
                self.setSubmitting(false)
                self.presentError(error)
            }
        }
    }

    // MARK: - Keyboard Handling

    private func observeKeyboardNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification,
            object: nil
        )
    }

    @objc
    private func handleKeyboardWillChangeFrame(_ notification: Notification) {
        guard let frameValue = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue else {
            return
        }
        let keyboardFrame = view.convert(frameValue.cgRectValue, from: nil)
        let overlap = max(0, view.bounds.maxY - keyboardFrame.minY - view.safeAreaInsets.bottom)
        scrollView.contentInset.bottom = overlap
        scrollView.verticalScrollIndicatorInsets.bottom = overlap
    }

    @objc
    private func handleKeyboardWillHide(_ notification: Notification) {
        scrollView.contentInset.bottom = 0
        scrollView.verticalScrollIndicatorInsets.bottom = 0
    }
}

extension FavoriteEditorViewController: UITextViewDelegate {
    public func textViewDidChange(_ textView: UITextView) {
        updateCommentPlaceholderVisibility()
    }
}
#endif
