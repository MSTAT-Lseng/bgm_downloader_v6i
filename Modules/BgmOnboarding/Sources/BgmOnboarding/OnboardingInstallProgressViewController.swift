// BgmOnboarding
// Modal progress popup displayed while downloading and installing selected preset modules.

#if canImport(UIKit)
import UIKit

final class OnboardingInstallProgressViewController: UIViewController {
    var onCompleteAndDismiss: (() -> Void)?
    var onRetrySelection: (() -> Void)?

    private let successActionTitle: String
    private let failureContinueActionTitle: String
    private var installTask: Task<Void, Never>?

    private let cardView: UIView = {
        let view = UIView()
        view.backgroundColor = .secondarySystemGroupedBackground
        view.layer.cornerRadius = 18
        view.layer.cornerCurve = .continuous
        view.layer.shadowColor = UIColor.black.cgColor
        view.layer.shadowOpacity = 0.16
        view.layer.shadowRadius = 20
        view.layer.shadowOffset = CGSize(width: 0, height: 8)
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let activityIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .large)
        indicator.hidesWhenStopped = true
        return indicator
    }()

    private let statusIconView: UIImageView = {
        let view = UIImageView()
        view.contentMode = .scaleAspectFit
        view.isHidden = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    private let detailLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    private let progressView: UIProgressView = {
        let view = UIProgressView(progressViewStyle: .default)
        view.progress = 0
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let countLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        return label
    }()

    private let failureScrollView: UIScrollView = {
        let view = UIScrollView()
        view.backgroundColor = .tertiarySystemGroupedBackground
        view.layer.cornerRadius = 10
        view.layer.cornerCurve = .continuous
        view.isHidden = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let failureTextLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .caption1)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private lazy var retrySelectionButton: UIButton = {
        var config = UIButton.Configuration.gray()
        config.title = "返回重选"
        config.cornerStyle = .medium
        let button = UIButton(configuration: config)
        button.addTarget(self, action: #selector(handleRetrySelection), for: .touchUpInside)
        return button
    }()

    private lazy var finishButton: UIButton = {
        var config = UIButton.Configuration.filled()
        config.title = "开始使用"
        config.cornerStyle = .medium
        let button = UIButton(configuration: config)
        button.addTarget(self, action: #selector(handleFinish), for: .touchUpInside)
        return button
    }()

    private lazy var buttonsStack: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [retrySelectionButton, finishButton])
        stack.axis = .horizontal
        stack.distribution = .fillEqually
        stack.spacing = 10
        stack.isHidden = true
        return stack
    }()

    init(
        successActionTitle: String = "开始使用",
        failureContinueActionTitle: String = "完成进入"
    ) {
        self.successActionTitle = successActionTitle
        self.failureContinueActionTitle = failureContinueActionTitle
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
        isModalInPresentation = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        installTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        setupViews()
    }

    func startInstallation(
        modules: [PresetModuleItem],
        installer: @escaping @Sendable (PresetModuleItem) async throws -> Void,
        onAnyInstalled: @escaping @MainActor () -> Void
    ) {
        installTask?.cancel()
        loadViewIfNeeded()

        let total = modules.count
        activityIndicator.startAnimating()
        statusIconView.isHidden = true
        titleLabel.text = "正在安装推荐模块"
        detailLabel.text = total > 0 ? "准备下载 \(total) 个模块…" : "没有待安装的模块"
        progressView.setProgress(0, animated: false)
        progressView.isHidden = false
        countLabel.text = "0 / \(total)"
        countLabel.isHidden = false
        failureScrollView.isHidden = true
        buttonsStack.isHidden = true

        installTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var successCount = 0
            var failures: [(name: String, message: String)] = []

            for (index, module) in modules.enumerated() {
                if Task.isCancelled { return }
                self.detailLabel.text = "正在下载并安装：\(module.name)"
                self.countLabel.text = "\(index) / \(total)"
                let startProgress = Float(index) / Float(max(total, 1))
                self.progressView.setProgress(startProgress, animated: true)

                do {
                    try await installer(module)
                    successCount += 1
                    BgmOnboarding.logger.i("Installed preset module '\(module.package)' v\(module.versionName)")
                } catch {
                    failures.append((name: module.name, message: error.localizedDescription))
                    BgmOnboarding.logger.e("Failed to install preset module '\(module.package)'", error: error)
                }

                let completed = index + 1
                let progress = Float(completed) / Float(max(total, 1))
                self.progressView.setProgress(progress, animated: true)
                self.countLabel.text = "\(completed) / \(total)"
            }

            if successCount > 0 {
                onAnyInstalled()
            }

            self.showCompletion(successCount: successCount, failures: failures)
        }
    }

    private func showCompletion(successCount: Int, failures: [(name: String, message: String)]) {
        activityIndicator.stopAnimating()
        statusIconView.isHidden = false

        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 38, weight: .semibold)
        if failures.isEmpty {
            statusIconView.image = UIImage(systemName: "checkmark.circle.fill", withConfiguration: symbolConfig)
            statusIconView.tintColor = .systemGreen
            titleLabel.text = "安装完成"
            detailLabel.text = "已成功安装 \(successCount) 个推荐模块。"
            failureScrollView.isHidden = true

            retrySelectionButton.isHidden = true
            var config = finishButton.configuration ?? .filled()
            config.title = successActionTitle
            finishButton.configuration = config
        } else {
            statusIconView.image = UIImage(
                systemName: "exclamationmark.triangle.fill",
                withConfiguration: symbolConfig
            )
            statusIconView.tintColor = successCount > 0 ? .systemOrange : .systemRed
            titleLabel.text = successCount > 0 ? "部分模块安装失败" : "安装失败"
            detailLabel.text = successCount > 0
                ? "成功安装 \(successCount) 个，失败 \(failures.count) 个。"
                : "共 \(failures.count) 个模块安装失败，请检查网络或代理设置。"

            failureTextLabel.text = failures
                .map { "• \($0.name)：\($0.message)" }
                .joined(separator: "\n")
            failureScrollView.isHidden = false

            retrySelectionButton.isHidden = false
            var config = finishButton.configuration ?? .filled()
            config.title = failureContinueActionTitle
            finishButton.configuration = config
        }

        buttonsStack.isHidden = false
    }

    private func setupViews() {
        failureScrollView.addSubview(failureTextLabel)

        let statusContainer = UIView()
        statusContainer.translatesAutoresizingMaskIntoConstraints = false
        activityIndicator.translatesAutoresizingMaskIntoConstraints = false
        statusContainer.addSubview(activityIndicator)
        statusContainer.addSubview(statusIconView)

        let stack = UIStackView(arrangedSubviews: [
            statusContainer,
            titleLabel,
            detailLabel,
            progressView,
            countLabel,
            failureScrollView,
            buttonsStack,
        ])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 12
        stack.setCustomSpacing(6, after: titleLabel)
        stack.setCustomSpacing(8, after: progressView)
        stack.setCustomSpacing(16, after: failureScrollView)
        stack.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(cardView)
        cardView.addSubview(stack)

        let maxCardWidthConstraint = cardView.widthAnchor.constraint(equalToConstant: 340)
        maxCardWidthConstraint.priority = .defaultHigh

        let failureHeightConstraint = failureScrollView.heightAnchor.constraint(lessThanOrEqualToConstant: 140)
        failureHeightConstraint.priority = .required

        NSLayoutConstraint.activate([
            cardView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            cardView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            cardView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            cardView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
            cardView.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            maxCardWidthConstraint,

            stack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -20),

            statusContainer.heightAnchor.constraint(equalToConstant: 44),
            activityIndicator.centerXAnchor.constraint(equalTo: statusContainer.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(equalTo: statusContainer.centerYAnchor),
            statusIconView.centerXAnchor.constraint(equalTo: statusContainer.centerXAnchor),
            statusIconView.centerYAnchor.constraint(equalTo: statusContainer.centerYAnchor),
            statusIconView.widthAnchor.constraint(equalToConstant: 42),
            statusIconView.heightAnchor.constraint(equalToConstant: 42),

            progressView.heightAnchor.constraint(equalToConstant: 4),

            failureTextLabel.topAnchor.constraint(equalTo: failureScrollView.contentLayoutGuide.topAnchor, constant: 10),
            failureTextLabel.leadingAnchor.constraint(equalTo: failureScrollView.contentLayoutGuide.leadingAnchor, constant: 12),
            failureTextLabel.trailingAnchor.constraint(equalTo: failureScrollView.contentLayoutGuide.trailingAnchor, constant: -12),
            failureTextLabel.bottomAnchor.constraint(equalTo: failureScrollView.contentLayoutGuide.bottomAnchor, constant: -10),
            failureTextLabel.widthAnchor.constraint(equalTo: failureScrollView.frameLayoutGuide.widthAnchor, constant: -24),
            failureHeightConstraint,

            buttonsStack.heightAnchor.constraint(equalToConstant: 46),
        ])
    }

    @objc private func handleRetrySelection() {
        dismiss(animated: true) { [weak self] in
            self?.onRetrySelection?()
        }
    }

    @objc private func handleFinish() {
        onCompleteAndDismiss?()
    }
}
#endif
