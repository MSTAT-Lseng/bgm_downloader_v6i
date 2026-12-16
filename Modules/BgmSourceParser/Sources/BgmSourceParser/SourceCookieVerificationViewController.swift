#if canImport(UIKit) && canImport(WebKit)
import UIKit
import WebKit

/// Interactive `WKWebView` controller that lets the user complete captcha / anti-bot verification
/// for a search source, extracts the resulting cookies into the source's `SourcePersistentStore`,
/// and validates them using the source module's `verifyCookie` JavaScript function.
public final class SourceCookieVerificationViewController: UIViewController, WKNavigationDelegate {
    private let session: SourceParserSession
    private let challenge: SourceCookieChallenge
    private let autoVerifyOnNavigationFinish: Bool
    private let onCompletion: ((Bool) -> Void)?

    private var webView: WKWebView!
    private let progressView = UIProgressView(progressViewStyle: .bar)
    private var progressObservation: NSKeyValueObservation?
    private var isVerifying = false
    private var hasFinished = false

    /// - Parameters:
    ///   - session: Active `SourceParserSession` whose persistent store receives the verified cookies.
    ///   - challenge: Challenge descriptor returned by `.requiresCookieVerification`.
    ///   - autoVerifyOnNavigationFinish: When `true`, automatically checks cookie validity silently after page loads.
    ///   - onCompletion: Invoked once when verification succeeds (`true`) or is cancelled (`false`).
    public init(
        session: SourceParserSession,
        challenge: SourceCookieChallenge,
        autoVerifyOnNavigationFinish: Bool = true,
        onCompletion: ((Bool) -> Void)? = nil
    ) {
        self.session = session
        self.challenge = challenge
        self.autoVerifyOnNavigationFinish = autoVerifyOnNavigationFinish
        self.onCompletion = onCompletion
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        progressObservation?.invalidate()
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = "\(challenge.sourceName) · 安全验证"

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "取消",
            style: .plain,
            target: self,
            action: #selector(handleCancelTapped)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "完成验证",
            style: .done,
            target: self,
            action: #selector(handleVerifyTapped)
        )

        setupWebView()
        setupProgressBar()
        seedCookiesAndLoadPage()
        BgmSourceParser.logger.i("[\(challenge.packageName)] Opened cookie verification page: \(challenge.verificationURL.absoluteString)")
    }

    private func setupWebView() {
        let config = WKWebViewConfiguration()
        // Use an isolated data store per verification flow so cookies never bleed across unrelated source modules.
        config.websiteDataStore = .nonPersistent()

        let createdWebView = WKWebView(frame: .zero, configuration: config)
        createdWebView.translatesAutoresizingMaskIntoConstraints = false
        createdWebView.customUserAgent = challenge.userAgent
        createdWebView.navigationDelegate = self
        view.addSubview(createdWebView)

        NSLayoutConstraint.activate([
            createdWebView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            createdWebView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            createdWebView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            createdWebView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        self.webView = createdWebView

        progressObservation = createdWebView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
            guard let self else { return }
            let progress = Float(view.estimatedProgress)
            self.progressView.setProgress(progress, animated: true)
            self.progressView.isHidden = progress >= 1.0
        }
    }

    private func setupProgressBar() {
        progressView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(progressView)
        NSLayoutConstraint.activate([
            progressView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            progressView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    private func seedCookiesAndLoadPage() {
        let existingCookies = session.store
            .cookies()
            .compactMap { $0.toHTTPCookie(fallbackURL: challenge.verificationURL) }

        let cookieStore = webView.configuration.websiteDataStore.httpCookieStore
        let group = DispatchGroup()
        for cookie in existingCookies {
            group.enter()
            cookieStore.setCookie(cookie) {
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            let request = URLRequest(url: self.challenge.verificationURL)
            self.webView.load(request)
        }
    }

    // MARK: - User Actions

    @objc private func handleCancelTapped() {
        finish(succeeded: false)
    }

    @objc private func handleVerifyTapped() {
        extractAndValidateCookies(userInitiated: true)
    }

    // MARK: - WKNavigationDelegate

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard autoVerifyOnNavigationFinish else { return }
        extractAndValidateCookies(userInitiated: false)
    }

    public func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        BgmSourceParser.logger.e("[\(challenge.packageName)] Cookie verification page failed to load", error: error)
        presentAlert(title: "加载验证页面失败", message: error.localizedDescription)
    }

    // MARK: - Cookie Extraction & Validation

    private func extractAndValidateCookies(userInitiated: Bool) {
        guard !isVerifying && !hasFinished else { return }
        isVerifying = true
        if userInitiated {
            navigationItem.rightBarButtonItem?.isEnabled = false
        }

        let cookieStore = webView.configuration.websiteDataStore.httpCookieStore
        cookieStore.getAllCookies { [weak self] cookies in
            guard let self else { return }
            Task { @MainActor in
                defer {
                    self.isVerifying = false
                    if !self.hasFinished {
                        self.navigationItem.rightBarButtonItem?.isEnabled = true
                    }
                }

                do {
                    try self.session.store.saveHTTPCookies(cookies)
                    let valid = try await self.session.verifyStoredCookies()
                    if valid {
                        BgmSourceParser.logger.i("[\(self.challenge.packageName)] Cookie verification succeeded (\(cookies.count) cookies saved)")
                        self.finish(succeeded: true)
                    } else if userInitiated {
                        BgmSourceParser.logger.w("[\(self.challenge.packageName)] Cookie verification check did not pass yet")
                        self.presentAlert(
                            title: "验证尚未通过",
                            message: "请先在页面中完成验证码或人机校验，然后再点击“完成验证”。"
                        )
                    }
                } catch {
                    BgmSourceParser.logger.e("[\(self.challenge.packageName)] Cookie verification check failed", error: error)
                    if userInitiated {
                        self.presentAlert(title: "校验失败", message: error.localizedDescription)
                    }
                }
            }
        }
    }

    private func finish(succeeded: Bool) {
        guard !hasFinished else { return }
        hasFinished = true
        if presentingViewController != nil {
            dismiss(animated: true) { [onCompletion] in
                onCompletion?(succeeded)
            }
        } else {
            onCompletion?(succeeded)
        }
    }

    private func presentAlert(title: String, message: String) {
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }
}
#endif
