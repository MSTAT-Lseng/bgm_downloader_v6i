// BgmOnboarding
// Standalone dismissible sheet presenting only the recommended modules page.

#if canImport(UIKit)
import UIKit

/// Presents only the recommended source modules page (no welcome or proxy screens).
public final class PresetModulesViewController: UIViewController {
    private let catalogClient: PresetModuleClient
    private let installedModulesProvider: InstalledPresetModulesProvider
    private let installModule: OnboardingViewController.ModuleInstaller
    private let onDidInstallModules: (@MainActor () -> Void)?

    private var selectedModules: [PresetModuleItem] = []
    private var fetchCatalogTask: Task<Void, Never>?

    private lazy var closeButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.title = "关闭"
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)
        let button = UIButton(configuration: config)
        button.addTarget(self, action: #selector(handleCloseTapped), for: .touchUpInside)
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()

    private lazy var topBarView: UIView = {
        let container = UIView()
        container.backgroundColor = .systemBackground
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(closeButton)

        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 44),
            closeButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            closeButton.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        return container
    }()

    private lazy var modulesPage: OnboardingPresetModulesPageView = {
        let page = OnboardingPresetModulesPageView()
        page.translatesAutoresizingMaskIntoConstraints = false
        page.onSelectionChanged = { [weak self] items in
            self?.selectedModules = items
            self?.updateInstallButton()
        }
        page.onRetryTapped = { [weak self] in
            self?.loadPresetCatalog()
        }
        return page
    }()

    private lazy var installButton: UIButton = {
        var config = UIButton.Configuration.filled()
        config.title = "安装已选"
        config.cornerStyle = .large
        let button = UIButton(configuration: config)
        button.isEnabled = false
        button.addTarget(self, action: #selector(handleInstallTapped), for: .touchUpInside)
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()

    private lazy var bottomBarView: UIView = {
        let container = UIView()
        container.backgroundColor = .systemBackground
        container.translatesAutoresizingMaskIntoConstraints = false

        let separator = UIView()
        separator.backgroundColor = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(separator)
        container.addSubview(installButton)

        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: container.topAnchor),
            separator.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale),

            installButton.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            installButton.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            installButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            installButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            installButton.heightAnchor.constraint(equalToConstant: 50),
        ])
        return container
    }()

    public init(
        catalogClient: PresetModuleClient = PresetModuleClient(),
        installedModulesProvider: @escaping InstalledPresetModulesProvider,
        installModule: @escaping OnboardingViewController.ModuleInstaller,
        onDidInstallModules: (@MainActor () -> Void)? = nil
    ) {
        self.catalogClient = catalogClient
        self.installedModulesProvider = installedModulesProvider
        self.installModule = installModule
        self.onDidInstallModules = onDidInstallModules
        super.init(nibName: nil, bundle: nil)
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
        view.backgroundColor = .systemBackground
        setupViews()
        updateInstallButton()
        loadPresetCatalog()
    }

    private func setupViews() {
        let bottomBackgroundView = UIView()
        bottomBackgroundView.backgroundColor = .systemBackground
        bottomBackgroundView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(topBarView)
        view.addSubview(modulesPage)
        view.addSubview(bottomBackgroundView)
        view.addSubview(bottomBarView)

        NSLayoutConstraint.activate([
            topBarView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            topBarView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topBarView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            modulesPage.topAnchor.constraint(equalTo: topBarView.bottomAnchor),
            modulesPage.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            modulesPage.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            modulesPage.bottomAnchor.constraint(equalTo: bottomBarView.topAnchor),

            bottomBarView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomBarView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomBarView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),

            bottomBackgroundView.topAnchor.constraint(equalTo: bottomBarView.topAnchor),
            bottomBackgroundView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomBackgroundView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomBackgroundView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func updateInstallButton() {
        var config = installButton.configuration ?? .filled()
        let count = selectedModules.count
        config.title = count > 0 ? "安装已选 (\(count))" : "安装已选"
        installButton.configuration = config
        installButton.isEnabled = count > 0
    }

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
                OnboardingPreferences.shared.establishBaselineIfNeeded(catalog)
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

        let progressController = OnboardingInstallProgressViewController(
            successActionTitle: "完成",
            failureContinueActionTitle: "关闭"
        )
        progressController.onRetrySelection = { [weak self] in
            self?.refreshInstalledModules()
        }
        progressController.onCompleteAndDismiss = { [weak self, weak progressController] in
            progressController?.dismiss(animated: true) { [weak self] in
                self?.dismiss(animated: true)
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

    @objc private func handleCloseTapped() {
        dismiss(animated: true)
    }

    @objc private func handleInstallTapped() {
        presentInstallProgress(for: modulesPage.selectedModules())
    }
}
#endif
