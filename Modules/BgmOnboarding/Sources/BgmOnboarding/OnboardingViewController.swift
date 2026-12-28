// BgmOnboarding
// Non-dismissible 3-page first-launch onboarding sheet controller.

#if canImport(UIKit)
import UIKit

/// Presents the mandatory first-launch onboarding flow (welcome, network proxy, preset modules).
public final class OnboardingViewController: UIViewController {
    public typealias ModuleInstaller = @Sendable (PresetModuleItem) async throws -> Void

    private static let pageCount = 3

    private let preferences: OnboardingPreferences
    private let catalogClient: PresetModuleClient
    private let installedModulesProvider: InstalledPresetModulesProvider
    private let installModule: ModuleInstaller
    private let onDidInstallModules: (@MainActor () -> Void)?
    private let onFinished: (@MainActor () -> Void)?

    private var currentPage = 0
    private var selectedModules: [PresetModuleItem] = []
    private var lastScrollWidth: CGFloat = 0
    private var fetchCatalogTask: Task<Void, Never>?
    private var isFinishing = false

    private lazy var backBarButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "chevron.left")
        config.title = "上一步"
        config.imagePadding = 4
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6)
        let button = UIButton(configuration: config)
        button.isHidden = true
        button.addTarget(self, action: #selector(handleBackTapped), for: .touchUpInside)
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()

    private let pageControl: UIPageControl = {
        let control = UIPageControl()
        control.numberOfPages = OnboardingViewController.pageCount
        control.currentPage = 0
        control.isUserInteractionEnabled = false
        control.currentPageIndicatorTintColor = .systemBlue
        control.pageIndicatorTintColor = .tertiaryLabel
        control.translatesAutoresizingMaskIntoConstraints = false
        return control
    }()

    private lazy var topBarView: UIView = {
        let container = UIView()
        container.backgroundColor = .systemBackground
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(backBarButton)
        container.addSubview(pageControl)

        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 48),

            backBarButton.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            backBarButton.centerYAnchor.constraint(equalTo: container.centerYAnchor),

            pageControl.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            pageControl.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        return container
    }()

    private lazy var scrollView: UIScrollView = {
        let view = UIScrollView()
        view.isPagingEnabled = true
        view.showsHorizontalScrollIndicator = false
        view.showsVerticalScrollIndicator = false
        view.bounces = false
        view.delegate = self
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let pagesStackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.distribution = .fillEqually
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private lazy var welcomePage = OnboardingInfoPageView(
        image: OnboardingResources.image(named: "welcome_smile"),
        title: "欢迎使用番剧下载",
        subtitle: "番剧下载是一个集合了多个网站的一站式看番软件，为你提供以下服务：",
        highlights: [
            .init(
                symbolName: "calendar",
                tintColor: .systemBlue,
                title: "番剧日历",
                detail: "查看正在放映的动漫与每周播出安排"
            ),
            .init(
                symbolName: "star.fill",
                tintColor: .systemOrange,
                title: "收藏管理",
                detail: "添加和管理番剧收藏，记录评分与观看状态"
            ),
            .init(
                symbolName: "globe",
                tintColor: .systemGreen,
                title: "搜索源",
                detail: "添加、删除或制作搜索源，将网站快速变成模块"
            ),
        ]
    )

    private lazy var proxyPage = OnboardingInfoPageView(
        image: OnboardingResources.image(named: "welcome_proxy"),
        title: "使用网络代理",
        subtitle: "为确保各项功能正常使用，请留意以下网络环境提示：",
        highlights: [
            .init(
                symbolName: "network",
                tintColor: .systemBlue,
                title: "部分功能需代理访问",
                detail: "由于部分功能在国内因网络原因不可用，你可能需要使用科学上网方式访问"
            ),
            .init(
                symbolName: "arrow.triangle.2.circlepath",
                tintColor: .systemOrange,
                title: "按需切回国内网络",
                detail: "某些动漫网站仅允许中国大陆用户访问，遇到限制时请切换回国内网络环境"
            ),
            .init(
                symbolName: "info.circle",
                tintColor: .secondaryLabel,
                title: "代理配置说明",
                detail: "本软件暂不提供代理工具或配置教程，请自行准备并管理网络环境"
            ),
        ]
    )

    private lazy var modulesPage: OnboardingPresetModulesPageView = {
        let page = OnboardingPresetModulesPageView()
        page.onSelectionChanged = { [weak self] items in
            self?.selectedModules = items
            self?.updateBottomButtons()
        }
        page.onRetryTapped = { [weak self] in
            self?.loadPresetCatalog()
        }
        return page
    }()

    private lazy var secondaryButton: UIButton = {
        var config = UIButton.Configuration.gray()
        config.title = "上一步"
        config.cornerStyle = .large
        let button = UIButton(configuration: config)
        button.addTarget(self, action: #selector(handleSecondaryTapped), for: .touchUpInside)
        button.isHidden = true
        return button
    }()

    private lazy var primaryButton: UIButton = {
        var config = UIButton.Configuration.filled()
        config.title = "下一步"
        config.cornerStyle = .large
        let button = UIButton(configuration: config)
        button.addTarget(self, action: #selector(handlePrimaryTapped), for: .touchUpInside)
        return button
    }()

    private lazy var buttonsStack: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [secondaryButton, primaryButton])
        stack.axis = .horizontal
        stack.spacing = 12
        stack.distribution = .fillEqually
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private lazy var bottomBarView: UIView = {
        let container = UIView()
        container.backgroundColor = .systemBackground
        container.translatesAutoresizingMaskIntoConstraints = false

        let separator = UIView()
        separator.backgroundColor = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(separator)
        container.addSubview(buttonsStack)

        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: container.topAnchor),
            separator.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale),

            buttonsStack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            buttonsStack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            buttonsStack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            buttonsStack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            buttonsStack.heightAnchor.constraint(equalToConstant: 50),
        ])
        return container
    }()

    public init(
        preferences: OnboardingPreferences = .shared,
        catalogClient: PresetModuleClient = PresetModuleClient(),
        installedModulesProvider: @escaping InstalledPresetModulesProvider = { [:] },
        installModule: @escaping ModuleInstaller,
        onDidInstallModules: (@MainActor () -> Void)? = nil,
        onFinished: (@MainActor () -> Void)? = nil
    ) {
        self.preferences = preferences
        self.catalogClient = catalogClient
        self.installedModulesProvider = installedModulesProvider
        self.installModule = installModule
        self.onDidInstallModules = onDidInstallModules
        self.onFinished = onFinished
        super.init(nibName: nil, bundle: nil)
        isModalInPresentation = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        fetchCatalogTask?.cancel()
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        isModalInPresentation = true
        view.backgroundColor = .systemBackground
        setupViews()
        updatePageUI()
        loadPresetCatalog()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = scrollView.bounds.width
        guard width > 0, abs(width - lastScrollWidth) > 0.5 else { return }
        lastScrollWidth = width
        scrollView.setContentOffset(CGPoint(x: CGFloat(currentPage) * width, y: 0), animated: false)
    }

    // MARK: - Private Setup

    private func setupViews() {
        pagesStackView.addArrangedSubview(welcomePage)
        pagesStackView.addArrangedSubview(proxyPage)
        pagesStackView.addArrangedSubview(modulesPage)

        scrollView.addSubview(pagesStackView)

        view.addSubview(topBarView)
        view.addSubview(scrollView)
        view.addSubview(bottomBarView)

        let bottomBackgroundView = UIView()
        bottomBackgroundView.backgroundColor = .systemBackground
        bottomBackgroundView.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(bottomBackgroundView, belowSubview: bottomBarView)

        NSLayoutConstraint.activate([
            topBarView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            topBarView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topBarView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: topBarView.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomBarView.topAnchor),

            pagesStackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            pagesStackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            pagesStackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            pagesStackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            pagesStackView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
            pagesStackView.widthAnchor.constraint(
                equalTo: scrollView.frameLayoutGuide.widthAnchor,
                multiplier: CGFloat(Self.pageCount)
            ),

            bottomBarView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomBarView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomBarView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),

            bottomBackgroundView.topAnchor.constraint(equalTo: bottomBarView.topAnchor),
            bottomBackgroundView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomBackgroundView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomBackgroundView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    // MARK: - Navigation & State

    private func goToPage(_ page: Int, animated: Bool = true) {
        let clamped = max(0, min(Self.pageCount - 1, page))
        currentPage = clamped
        let offsetX = CGFloat(clamped) * scrollView.bounds.width
        scrollView.setContentOffset(CGPoint(x: offsetX, y: 0), animated: animated)
        updatePageUI()
    }

    private func updatePageUI() {
        pageControl.currentPage = currentPage
        backBarButton.isHidden = (currentPage == 0)
        updateBottomButtons()
    }

    private func updateBottomButtons() {
        var secondaryConfig = secondaryButton.configuration ?? .gray()
        var primaryConfig = primaryButton.configuration ?? .filled()

        switch currentPage {
        case 0:
            secondaryButton.isHidden = true
            primaryConfig.title = "下一步"
            primaryButton.isEnabled = true
        case 1:
            secondaryButton.isHidden = false
            secondaryConfig.title = "上一步"
            primaryConfig.title = "下一步"
            primaryButton.isEnabled = true
        default:
            secondaryButton.isHidden = false
            secondaryConfig.title = "跳过"
            let count = selectedModules.count
            primaryConfig.title = count > 0 ? "安装已选 (\(count))" : "安装已选"
            primaryButton.isEnabled = count > 0
        }

        secondaryButton.configuration = secondaryConfig
        primaryButton.configuration = primaryConfig
    }

    // MARK: - Preset Catalog & Installation

    private func loadPresetCatalog() {
        fetchCatalogTask?.cancel()
        modulesPage.setLoading()
        let client = catalogClient
        let provider = installedModulesProvider

        fetchCatalogTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                async let fetchedCatalog = client.fetchCatalog()
                async let installed = provider()
                let (catalog, installedMap) = (try await fetchedCatalog, await installed)
                guard !Task.isCancelled else { return }
                self.preferences.rememberRecommendations(catalog.allModules)
                self.modulesPage.setCatalog(catalog, installedModules: installedMap)
            } catch {
                guard !Task.isCancelled else { return }
                self.modulesPage.setError(error.localizedDescription)
            }
        }
    }

    private func refreshInstalledModules() {
        let provider = installedModulesProvider
        Task { @MainActor [weak self] in
            guard let self else { return }
            let installedMap = await provider()
            self.modulesPage.updateInstalledModules(installedMap)
        }
    }

    private func presentInstallProgress(for modules: [PresetModuleItem]) {
        guard !modules.isEmpty, presentedViewController == nil else { return }

        let progressController = OnboardingInstallProgressViewController()
        progressController.onRetrySelection = { [weak self] in
            self?.refreshInstalledModules()
        }
        progressController.onCompleteAndDismiss = { [weak self, weak progressController] in
            guard let self else { return }
            progressController?.dismiss(animated: true) { [weak self] in
                self?.completeOnboardingAndDismiss()
            }
        }
        present(progressController, animated: true) { [weak self, weak progressController] in
            guard let self, let progressController else { return }
            let installer = self.installModule
            let didInstall = self.onDidInstallModules
            progressController.startInstallation(
                modules: modules,
                installer: installer,
                onAnyInstalled: {
                    didInstall?()
                }
            )
        }
    }

    private func completeOnboardingAndDismiss() {
        guard !isFinishing else { return }
        isFinishing = true
        fetchCatalogTask?.cancel()
        preferences.markCompleted()
        isModalInPresentation = false
        BgmOnboarding.logger.i("Onboarding flow completed")
        dismiss(animated: true) { [weak self] in
            self?.onFinished?()
        }
    }

    // MARK: - Actions

    @objc private func handleBackTapped() {
        goToPage(currentPage - 1)
    }

    @objc private func handleSecondaryTapped() {
        if currentPage == 1 {
            goToPage(0)
        } else if currentPage == 2 {
            completeOnboardingAndDismiss()
        }
    }

    @objc private func handlePrimaryTapped() {
        if currentPage < Self.pageCount - 1 {
            goToPage(currentPage + 1)
        } else {
            presentInstallProgress(for: modulesPage.selectedModules())
        }
    }
}

extension OnboardingViewController: UIScrollViewDelegate {
    public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        syncCurrentPage(with: scrollView)
    }

    public func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        syncCurrentPage(with: scrollView)
    }

    private func syncCurrentPage(with scrollView: UIScrollView) {
        let width = scrollView.bounds.width
        guard width > 0 else { return }
        let page = Int((scrollView.contentOffset.x / width).rounded())
        let clamped = max(0, min(Self.pageCount - 1, page))
        if clamped != currentPage {
            currentPage = clamped
            updatePageUI()
        }
    }
}
#endif
