// BgmDownload
// Bottom-sheet line picker and multi-select episode list for batch caching.

#if canImport(UIKit)
import UIKit

/// Sheet allowing the user to pick a play line and multi-select episodes to download.
public final class DownloadSelectionSheetViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private enum TableSection: Int, CaseIterable {
        case line
        case episodes
    }

    private let seriesTitle: String
    private let lines: [DownloadCatalogLine]
    private var selectedLineIndex: Int
    private var selectedEpisodeIndices: Set<Int>
    private var episodeStatuses: [DownloadExistingEpisodeStatus?] = []
    private var selectableEpisodeIndices: Set<Int> = []
    private let existingStatusProvider: ((URL) -> DownloadExistingEpisodeStatus?)?
    private let onConfirmDownload: (DownloadCatalogLine, [DownloadCatalogEpisode]) -> Void

    private let lineCell = SelectionLineCell(style: .default, reuseIdentifier: nil)
    private lazy var tableView: UITableView = {
        let view = UITableView(frame: .zero, style: .insetGrouped)
        view.backgroundColor = .systemGroupedBackground
        view.rowHeight = UITableView.automaticDimension
        view.estimatedRowHeight = 54
        view.dataSource = self
        view.delegate = self
        view.register(UITableViewCell.self, forCellReuseIdentifier: "DownloadEpisodeRow")
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private lazy var selectAllBarButton: UIBarButtonItem = {
        UIBarButtonItem(
            title: "全选",
            style: .plain,
            target: self,
            action: #selector(handleToggleSelectAll)
        )
    }()

    private lazy var downloadButton: UIButton = {
        var config = UIButton.Configuration.filled()
        config.title = "下载"
        config.cornerStyle = .large
        let button = UIButton(configuration: config)
        button.isEnabled = false
        button.addTarget(self, action: #selector(handleConfirmTapped), for: .touchUpInside)
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()

    private lazy var bottomBarView: UIView = {
        let container = UIView()
        container.backgroundColor = .systemGroupedBackground
        container.translatesAutoresizingMaskIntoConstraints = false

        let separator = UIView()
        separator.backgroundColor = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(separator)
        container.addSubview(downloadButton)

        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: container.topAnchor),
            separator.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale),

            downloadButton.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            downloadButton.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            downloadButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            downloadButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            downloadButton.heightAnchor.constraint(equalToConstant: 50),
        ])
        return container
    }()

    public init(
        seriesTitle: String,
        lines: [DownloadCatalogLine],
        initialLineIndex: Int,
        initialSelectedEpisode: (lineIndex: Int, episodeIndex: Int)?,
        existingStatusProvider: ((URL) -> DownloadExistingEpisodeStatus?)? = nil,
        onConfirmDownload: @escaping (DownloadCatalogLine, [DownloadCatalogEpisode]) -> Void
    ) {
        self.seriesTitle = seriesTitle
        self.lines = lines
        if lines.indices.contains(initialLineIndex) {
            self.selectedLineIndex = initialLineIndex
        } else {
            self.selectedLineIndex = 0
        }

        if let initial = initialSelectedEpisode,
           initial.lineIndex == self.selectedLineIndex,
           lines.indices.contains(self.selectedLineIndex),
           lines[self.selectedLineIndex].episodes.indices.contains(initial.episodeIndex) {
            self.selectedEpisodeIndices = [initial.episodeIndex]
        } else {
            self.selectedEpisodeIndices = []
        }

        self.existingStatusProvider = existingStatusProvider
        self.onConfirmDownload = onConfirmDownload
        super.init(nibName: nil, bundle: nil)
        title = "选择下载集数"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(handleCloseTapped)
        )
        navigationItem.rightBarButtonItem = selectAllBarButton
        configureNavigationBarAppearance()

        refreshEpisodeStatuses()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTasksUpdated(_:)),
            name: DownloadManager.didUpdateTasksNotification,
            object: nil
        )
        setupViews()
        configureLineMenu()
        updateActionStates()
    }

    private func configureNavigationBarAppearance() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = .systemGroupedBackground
        appearance.shadowColor = .clear

        navigationItem.standardAppearance = appearance
        navigationItem.scrollEdgeAppearance = appearance
        navigationItem.compactAppearance = appearance
        navigationItem.compactScrollEdgeAppearance = appearance
    }

    private func setupViews() {
        let bottomBackgroundView = UIView()
        bottomBackgroundView.backgroundColor = .systemGroupedBackground
        bottomBackgroundView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(tableView)
        view.addSubview(bottomBackgroundView)
        view.addSubview(bottomBarView)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: bottomBarView.topAnchor),

            bottomBarView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomBarView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomBarView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),

            bottomBackgroundView.topAnchor.constraint(equalTo: bottomBarView.topAnchor),
            bottomBackgroundView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomBackgroundView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomBackgroundView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private var currentEpisodes: [DownloadCatalogEpisode] {
        guard lines.indices.contains(selectedLineIndex) else { return [] }
        return lines[selectedLineIndex].episodes
    }

    private var allSelectableEpisodesSelected: Bool {
        !selectableEpisodeIndices.isEmpty && selectedEpisodeIndices.count == selectableEpisodeIndices.count
    }

    private func refreshEpisodeStatuses() {
        episodeStatuses = currentEpisodes.map { existingStatusProvider?($0.playPageURL) }
        selectableEpisodeIndices = Set(episodeStatuses.indices.filter { episodeStatuses[$0] != .completed })
        selectedEpisodeIndices.formIntersection(selectableEpisodeIndices)
    }

    @objc private func handleTasksUpdated(_ notification: Notification) {
        let previous = episodeStatuses
        refreshEpisodeStatuses()
        let changedRows = episodeStatuses.indices.compactMap { index -> IndexPath? in
            guard previous[index] != episodeStatuses[index] else { return nil }
            return IndexPath(row: index, section: TableSection.episodes.rawValue)
        }
        guard !changedRows.isEmpty else { return }
        UIView.performWithoutAnimation {
            tableView.reconfigureRows(at: changedRows)
        }
        updateActionStates()
    }

    private func reloadEpisodeSection() {
        tableView.reloadSections(IndexSet(integer: TableSection.episodes.rawValue), with: .none)
        updateActionStates()
    }

    private func configureLineMenu() {
        guard lines.indices.contains(selectedLineIndex) else { return }
        let actions = lines.enumerated().map { index, line in
            UIAction(
                title: line.title,
                state: index == selectedLineIndex ? .on : .off
            ) { [weak self] action in
                guard let self, self.selectedLineIndex != index else { return }
                self.selectedLineIndex = index
                self.selectedEpisodeIndices.removeAll()
                self.lineCell.lineButton.updateAccessibilityValue(action.title)
                self.refreshEpisodeStatuses()
                self.reloadEpisodeSection()
            }
        }
        // Keep the menu and its source cell in place during UIKit's dismissal animation.
        lineCell.lineButton.menu = UIMenu(options: .singleSelection, children: actions)
        lineCell.lineButton.setInitialTitle(lines[selectedLineIndex].title)
    }

    private func updateActionStates() {
        let selectedCount = selectedEpisodeIndices.count
        selectAllBarButton.isEnabled = !selectableEpisodeIndices.isEmpty
        selectAllBarButton.title = allSelectableEpisodesSelected ? "取消全选" : "全选"

        var config = downloadButton.configuration ?? .filled()
        config.title = selectedCount > 0 ? "下载（\(selectedCount)）" : "下载"
        downloadButton.configuration = config
        downloadButton.isEnabled = selectedCount > 0
        downloadButton.accessibilityLabel = selectedCount > 0 ? "下载已选的 \(selectedCount) 集" : "下载"

        if let header = tableView.headerView(forSection: TableSection.episodes.rawValue) {
            var content = header.defaultContentConfiguration()
            content.text = episodeSectionTitle
            header.contentConfiguration = content
        }
    }

    private var episodeSectionTitle: String {
        let total = currentEpisodes.count
        guard total > 0 else { return "选择集数" }
        return "选择集数（已选 \(selectedEpisodeIndices.count) / \(total) 集）"
    }

    // MARK: - Actions

    @objc private func handleCloseTapped() {
        dismiss(animated: true)
    }

    @objc private func handleToggleSelectAll() {
        guard lines.indices.contains(selectedLineIndex) else { return }
        refreshEpisodeStatuses()
        selectedEpisodeIndices = allSelectableEpisodesSelected ? [] : selectableEpisodeIndices
        reloadEpisodeSection()
    }

    @objc private func handleConfirmTapped() {
        guard lines.indices.contains(selectedLineIndex) else { return }
        refreshEpisodeStatuses()
        guard !selectedEpisodeIndices.isEmpty else {
            reloadEpisodeSection()
            return
        }
        let line = lines[selectedLineIndex]
        let chosen = selectedEpisodeIndices
            .sorted()
            .compactMap { index in
                line.episodes.indices.contains(index) ? line.episodes[index] : nil
            }
        guard !chosen.isEmpty else { return }
        BgmDownload.logger.i("Confirmed batch download for '\(seriesTitle)' (\(line.title), \(chosen.count) episodes)")
        onConfirmDownload(line, chosen)
    }

    // MARK: - UITableViewDataSource

    public func numberOfSections(in tableView: UITableView) -> Int {
        lines.isEmpty ? 0 : TableSection.allCases.count
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let kind = TableSection(rawValue: section) else { return 0 }
        switch kind {
        case .line:
            return 1
        case .episodes:
            return currentEpisodes.count
        }
    }

    public func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        TableSection(rawValue: section) == .episodes ? episodeSectionTitle : nil
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let kind = TableSection(rawValue: indexPath.section) else {
            return UITableViewCell()
        }
        if kind == .line {
            return lineCell
        }

        let cell = tableView.dequeueReusableCell(withIdentifier: "DownloadEpisodeRow", for: indexPath)
        let episode = currentEpisodes[indexPath.row]
        let isSelected = selectedEpisodeIndices.contains(indexPath.row)
        let existingStatus = episodeStatuses[indexPath.row]
        let isCompleted = existingStatus == .completed

        var content = cell.defaultContentConfiguration()
        content.text = episode.title
        content.textProperties.numberOfLines = 0
        content.textProperties.font = .preferredFont(forTextStyle: isSelected ? .headline : .body)
        content.textProperties.color = .label

        if let existingStatus {
            content.secondaryText = existingStatus.displayTitle
            content.secondaryTextProperties.font = .preferredFont(forTextStyle: .caption1)
            content.secondaryTextProperties.color = existingStatus == .completed ? .systemGreen : .systemOrange
        } else {
            content.secondaryText = nil
        }

        let symbolName = isSelected ? "checkmark.circle.fill" : "circle"
        let symbolConfig = UIImage.SymbolConfiguration(textStyle: .title3)
        content.image = UIImage(systemName: symbolName, withConfiguration: symbolConfig)
        content.imageProperties.tintColor = isSelected ? .tintColor : .tertiaryLabel
        content.directionalLayoutMargins.top = 12
        content.directionalLayoutMargins.bottom = 12
        cell.contentConfiguration = content
        cell.accessoryType = .none
        cell.selectionStyle = isCompleted ? .none : .default
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = episode.title
        if isCompleted {
            cell.accessibilityValue = existingStatus?.displayTitle
            cell.accessibilityTraits = [.button, .notEnabled]
            cell.accessibilityHint = nil
            return cell
        }
        cell.accessibilityValue = [
            isSelected ? "已勾选" : "未勾选",
            existingStatus?.displayTitle,
        ].compactMap { $0 }.joined(separator: "，")
        cell.accessibilityTraits = isSelected ? [.button, .selected] : .button
        cell.accessibilityHint = "轻点切换是否下载此集"
        return cell
    }

    // MARK: - UITableViewDelegate

    public func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        guard indexPath.section == TableSection.episodes.rawValue,
              selectableEpisodeIndices.contains(indexPath.row) else { return nil }
        return indexPath
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section == TableSection.episodes.rawValue,
              selectableEpisodeIndices.contains(indexPath.row) else { return }

        if selectedEpisodeIndices.contains(indexPath.row) {
            selectedEpisodeIndices.remove(indexPath.row)
        } else {
            selectedEpisodeIndices.insert(indexPath.row)
        }
        UIView.performWithoutAnimation {
            tableView.reloadRows(at: [indexPath], with: .none)
        }
        updateActionStates()
    }
}

private final class SelectionLineCell: UITableViewCell {
    private let promptLabel = UILabel()
    let lineButton = SelectionLineButton()
    private var regularConstraints: [NSLayoutConstraint] = []
    private var accessibilityConstraints: [NSLayoutConstraint] = []

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        isAccessibilityElement = false

        promptLabel.text = "选择线路"
        promptLabel.font = .preferredFont(forTextStyle: .body)
        promptLabel.adjustsFontForContentSizeCategory = true
        promptLabel.textColor = .label
        promptLabel.isAccessibilityElement = false
        promptLabel.setContentHuggingPriority(.required, for: .horizontal)
        promptLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        promptLabel.translatesAutoresizingMaskIntoConstraints = false

        lineButton.translatesAutoresizingMaskIntoConstraints = false

        // Add lineButton after promptLabel so full-row hit-testing checks lineButton first.
        contentView.addSubview(promptLabel)
        contentView.addSubview(lineButton)

        regularConstraints = [
            promptLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            promptLabel.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 12),
            promptLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -12),
            promptLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),

            lineButton.leadingAnchor.constraint(greaterThanOrEqualTo: promptLabel.trailingAnchor, constant: 8),
            lineButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            lineButton.topAnchor.constraint(equalTo: contentView.topAnchor),
            lineButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            lineButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 52),
        ]

        accessibilityConstraints = [
            promptLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            promptLabel.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -16),
            promptLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),

            lineButton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
            lineButton.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor),
            lineButton.topAnchor.constraint(equalTo: promptLabel.bottomAnchor),
            lineButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            lineButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ]

        updateLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            updateLayout()
        }
    }

    private func updateLayout() {
        let stacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        NSLayoutConstraint.deactivate(stacked ? regularConstraints : accessibilityConstraints)
        NSLayoutConstraint.activate(stacked ? accessibilityConstraints : regularConstraints)
        lineButton.contentHorizontalAlignment = stacked ? .leading : .trailing
    }
}

private final class SelectionLineButton: UIButton {
    override init(frame: CGRect) {
        super.init(frame: frame)
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = .tintColor
        config.titleLineBreakMode = .byTruncatingMiddle
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 16)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = .preferredFont(forTextStyle: .body)
            return outgoing
        }
        if #available(iOS 16.0, *) {
            config.indicator = .popup
        }
        configuration = config
        showsMenuAsPrimaryAction = true
        changesSelectionAsPrimaryAction = true
        titleLabel?.adjustsFontForContentSizeCategory = true
        contentHorizontalAlignment = .trailing
        setContentHuggingPriority(.defaultHigh, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        accessibilityLabel = "选择线路"
        accessibilityHint = "切换要下载的线路"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard let superview else {
            return super.point(inside: point, with: event)
        }
        return superview.bounds.contains(convert(point, to: superview))
    }

    func setInitialTitle(_ title: String) {
        configuration?.title = title
        accessibilityValue = title
    }

    func updateAccessibilityValue(_ title: String) {
        accessibilityValue = title
    }
}
#endif
