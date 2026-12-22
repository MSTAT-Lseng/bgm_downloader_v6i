// BgmOnboarding
// Screen 3 page view displaying recommended modules from `preset_list.json`.

#if canImport(UIKit)
import UIKit

final class OnboardingPresetModulesPageView: UIView {
    private struct Section {
        let channel: PresetModuleChannel
        let items: [PresetModuleItem]
    }

    var onSelectionChanged: (([PresetModuleItem]) -> Void)?
    var onRetryTapped: (() -> Void)?

    private var catalog = PresetModuleCatalog()
    private var sections: [Section] = []
    private var installedModules: [String: InstalledPresetModuleInfo] = [:]
    private var selectedPackages: Set<String> = []

    private let headerImageView: UIImageView = {
        let view = UIImageView(image: OnboardingResources.image(named: "welcome_modules"))
        view.contentMode = .scaleAspectFit
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let titleLabel: UILabel = {
        let label = UILabel()
        let baseFont = UIFont.preferredFont(forTextStyle: .title2)
        label.font = .systemFont(ofSize: baseFont.pointSize + 2, weight: .bold)
        label.adjustsFontForContentSizeCategory = true
        label.text = "安装推荐模块"
        label.textColor = .label
        label.textAlignment = .center
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private let subtitleLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.text = "安装这些搜索源模块，快速一站式看番。"
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private let selectionCountLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.text = "已选 0 / 0 个模块"
        return label
    }()

    private lazy var toggleSelectAllButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.title = "全选"
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
        let button = UIButton(configuration: config)
        button.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
        button.isEnabled = false
        button.addTarget(self, action: #selector(handleToggleSelectAll), for: .touchUpInside)
        return button
    }()

    private lazy var refreshButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "arrow.clockwise")
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
        let button = UIButton(configuration: config)
        button.accessibilityLabel = "刷新推荐模块列表"
        button.addTarget(self, action: #selector(handleRetryTapped), for: .touchUpInside)
        return button
    }()

    private lazy var toolbarView: UIView = {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let rightStack = UIStackView(arrangedSubviews: [toggleSelectAllButton, refreshButton])
        rightStack.axis = .horizontal
        rightStack.alignment = .center
        rightStack.spacing = 2
        rightStack.translatesAutoresizingMaskIntoConstraints = false

        selectionCountLabel.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(selectionCountLabel)
        container.addSubview(rightStack)

        NSLayoutConstraint.activate([
            selectionCountLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            selectionCountLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            selectionCountLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightStack.leadingAnchor, constant: -8),

            rightStack.topAnchor.constraint(equalTo: container.topAnchor, constant: 2),
            rightStack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            rightStack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -2),
        ])
        return container
    }()

    private lazy var tableView: UITableView = {
        let view = UITableView(frame: .zero, style: .insetGrouped)
        view.backgroundColor = .systemGroupedBackground
        view.rowHeight = UITableView.automaticDimension
        view.estimatedRowHeight = 76
        view.dataSource = self
        view.delegate = self
        view.register(PresetModuleCell.self, forCellReuseIdentifier: PresetModuleCell.reuseIdentifier)
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let stateContainerView: UIView = {
        let view = UIView()
        view.backgroundColor = .systemGroupedBackground
        view.isHidden = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let loadingIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.hidesWhenStopped = true
        return indicator
    }()

    private let stateIconView: UIImageView = {
        let config = UIImage.SymbolConfiguration(pointSize: 32, weight: .regular)
        let view = UIImageView(image: UIImage(systemName: "exclamationmark.triangle", withConfiguration: config))
        view.tintColor = .systemOrange
        view.contentMode = .scaleAspectFit
        return view
    }()

    private let stateTitleLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    private let stateDetailLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    private lazy var retryButton: UIButton = {
        var config = UIButton.Configuration.tinted()
        config.title = "重试"
        config.image = UIImage(systemName: "arrow.clockwise")
        config.imagePadding = 6
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 18, bottom: 8, trailing: 18)
        let button = UIButton(configuration: config)
        button.addTarget(self, action: #selector(handleRetryTapped), for: .touchUpInside)
        return button
    }()

    private lazy var stateStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [
            loadingIndicator,
            stateIconView,
            stateTitleLabel,
            stateDetailLabel,
            retryButton,
        ])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
        setLoading()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setLoading() {
        refreshButton.isEnabled = false
        toggleSelectAllButton.isEnabled = false
        tableView.isHidden = true
        stateContainerView.isHidden = false

        loadingIndicator.startAnimating()
        stateIconView.isHidden = true
        stateTitleLabel.text = "正在获取推荐模块列表…"
        stateDetailLabel.text = nil
        stateDetailLabel.isHidden = true
        retryButton.isHidden = true
    }

    func setCatalog(
        _ catalog: PresetModuleCatalog,
        installedModules: [String: InstalledPresetModuleInfo] = [:]
    ) {
        self.catalog = catalog
        self.installedModules = installedModules
        var builtSections: [Section] = []
        if !catalog.stable.isEmpty {
            builtSections.append(Section(channel: .stable, items: catalog.stable))
        }
        if !catalog.beta.isEmpty {
            builtSections.append(Section(channel: .beta, items: catalog.beta))
        }
        self.sections = builtSections

        pruneSelectionToSelectableModules()

        refreshButton.isEnabled = true
        loadingIndicator.stopAnimating()

        if catalog.isEmpty {
            tableView.isHidden = true
            stateContainerView.isHidden = false
            stateIconView.image = UIImage(
                systemName: "tray",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 32, weight: .regular)
            )
            stateIconView.tintColor = .tertiaryLabel
            stateIconView.isHidden = false
            stateTitleLabel.text = "暂无推荐模块"
            stateDetailLabel.text = nil
            stateDetailLabel.isHidden = true
            retryButton.isHidden = false
        } else {
            stateContainerView.isHidden = true
            tableView.isHidden = false
            tableView.reloadData()
        }

        updateSelectionControls()
        onSelectionChanged?(selectedModules())
    }

    func updateInstalledModules(_ installedModules: [String: InstalledPresetModuleInfo]) {
        self.installedModules = installedModules
        pruneSelectionToSelectableModules()
        if !tableView.isHidden {
            tableView.reloadData()
        }
        updateSelectionControls()
        onSelectionChanged?(selectedModules())
    }

    func setError(_ message: String) {
        refreshButton.isEnabled = true
        toggleSelectAllButton.isEnabled = false
        loadingIndicator.stopAnimating()

        tableView.isHidden = true
        stateContainerView.isHidden = false

        stateIconView.image = UIImage(
            systemName: "exclamationmark.triangle",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 32, weight: .regular)
        )
        stateIconView.tintColor = .systemOrange
        stateIconView.isHidden = false
        stateTitleLabel.text = message
        stateDetailLabel.text = "提示：若网络受限，可先开启代理后重试，或点击下方“跳过”稍后在“源”页面手动添加。"
        stateDetailLabel.isHidden = false
        retryButton.isHidden = false
        updateSelectionControls()
        onSelectionChanged?([])
    }

    func selectedModules() -> [PresetModuleItem] {
        selectableModules.filter { selectedPackages.contains($0.package) }
    }

    private func installState(for item: PresetModuleItem) -> PresetModuleInstallState {
        item.installState(installed: installedModules[item.package])
    }

    private var selectableModules: [PresetModuleItem] {
        catalog.allModules.filter { installState(for: $0).isSelectable }
    }

    private func pruneSelectionToSelectableModules() {
        let validPackages = Set(selectableModules.map(\.package))
        selectedPackages = selectedPackages.intersection(validPackages)
    }

    // MARK: - Private

    private func setupViews() {
        backgroundColor = .systemBackground

        let separator = UIView()
        separator.backgroundColor = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        stateContainerView.addSubview(stateStackView)

        addSubview(headerImageView)
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(toolbarView)
        addSubview(separator)
        addSubview(tableView)
        addSubview(stateContainerView)

        NSLayoutConstraint.activate([
            headerImageView.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            headerImageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            headerImageView.heightAnchor.constraint(equalToConstant: 112),
            headerImageView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            headerImageView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),

            titleLabel.topAnchor.constraint(equalTo: headerImageView.bottomAnchor, constant: 8),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            subtitleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            subtitleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),

            toolbarView.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 10),
            toolbarView.leadingAnchor.constraint(equalTo: leadingAnchor),
            toolbarView.trailingAnchor.constraint(equalTo: trailingAnchor),

            separator.topAnchor.constraint(equalTo: toolbarView.bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale),

            tableView.topAnchor.constraint(equalTo: separator.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: bottomAnchor),

            stateContainerView.topAnchor.constraint(equalTo: separator.bottomAnchor),
            stateContainerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            stateContainerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            stateContainerView.bottomAnchor.constraint(equalTo: bottomAnchor),

            stateStackView.centerXAnchor.constraint(equalTo: stateContainerView.centerXAnchor),
            stateStackView.centerYAnchor.constraint(equalTo: stateContainerView.centerYAnchor),
            stateStackView.leadingAnchor.constraint(greaterThanOrEqualTo: stateContainerView.leadingAnchor, constant: 28),
            stateStackView.trailingAnchor.constraint(lessThanOrEqualTo: stateContainerView.trailingAnchor, constant: -28),
        ])
    }

    private func updateSelectionControls() {
        let totalCount = catalog.allModules.count
        let selectableCount = selectableModules.count
        let selectedCount = selectedPackages.count

        var config = toggleSelectAllButton.configuration ?? .plain()
        if totalCount == 0 {
            selectionCountLabel.text = "已选 0 / 0 个模块"
            toggleSelectAllButton.isEnabled = false
            config.title = "全选"
        } else if selectableCount == 0 {
            selectionCountLabel.text = "全部推荐模块均为最新"
            toggleSelectAllButton.isEnabled = false
            config.title = "全选"
        } else {
            if selectableCount < totalCount {
                selectionCountLabel.text = "已选 \(selectedCount) / \(selectableCount) 个可安装模块"
            } else {
                selectionCountLabel.text = "已选 \(selectedCount) / \(selectableCount) 个模块"
            }
            toggleSelectAllButton.isEnabled = stateContainerView.isHidden
            config.title = (selectedCount == selectableCount) ? "取消全选" : "全选"
        }
        toggleSelectAllButton.configuration = config
    }

    @objc private func handleToggleSelectAll() {
        let selectablePackages = Set(selectableModules.map(\.package))
        guard !selectablePackages.isEmpty else { return }
        if selectedPackages.count == selectablePackages.count {
            selectedPackages.removeAll()
        } else {
            selectedPackages = selectablePackages
        }
        tableView.reloadData()
        updateSelectionControls()
        onSelectionChanged?(selectedModules())
    }

    @objc private func handleRetryTapped() {
        onRetryTapped?()
    }
}

extension OnboardingPresetModulesPageView: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].items.count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].channel.displayTitle
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: PresetModuleCell.reuseIdentifier,
            for: indexPath
        ) as? PresetModuleCell else {
            return UITableViewCell()
        }
        let section = sections[indexPath.section]
        let item = section.items[indexPath.row]
        let state = installState(for: item)
        cell.configure(
            with: item,
            channel: section.channel,
            installState: state,
            isSelected: state.isSelectable && selectedPackages.contains(item.package)
        )
        return cell
    }

    func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        let item = sections[indexPath.section].items[indexPath.row]
        return installState(for: item).isSelectable ? indexPath : nil
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let item = sections[indexPath.section].items[indexPath.row]
        guard installState(for: item).isSelectable else { return }
        if selectedPackages.contains(item.package) {
            selectedPackages.remove(item.package)
        } else {
            selectedPackages.insert(item.package)
        }
        tableView.reloadRows(at: [indexPath], with: .none)
        updateSelectionControls()
        onSelectionChanged?(selectedModules())
    }
}
#endif
