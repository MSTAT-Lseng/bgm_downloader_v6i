#if canImport(UIKit) && canImport(WebKit)
import BgmSourceParser
import UIKit
import WebKit

/// Loads source requests and playable URLs in an isolated in-app WebView with custom headers, cookies,
/// and module-provided WebView user scripts (ad-blocking, page beautification, etc.).
final class SourceBrowserViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private let action: SourceBrowserNavigationAction
    private let session: SourceParserSession
    private let stage: SourceWebViewFallbackStage
    private var webView: WKWebView!
    private let progressView = UIProgressView(progressViewStyle: .bar)
    private var progressObservation: NSKeyValueObservation?
    private var hasLeft = false

    init(
        action: SourceBrowserNavigationAction,
        session: SourceParserSession,
        stage: SourceWebViewFallbackStage
    ) {
        self.action = action
        self.session = session
        self.stage = stage
        super.init(nibName: nil, bundle: nil)
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .never
        if navigationController?.viewControllers.first === self {
            navigationItem.leftBarButtonItem = UIBarButtonItem(
                barButtonSystemItem: .close, target: self, action: #selector(closeModal)
            )
        }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = false
        if #available(iOS 15.4, *) {
            configuration.preferences.isElementFullscreenEnabled = true
        }

        let userContentController = WKUserContentController()
        let userScripts = session.webViewUserScripts(for: stage)
        for script in userScripts {
            let wkInjectionTime: WKUserScriptInjectionTime =
                (script.config.injectionTime == .documentStart) ? .atDocumentStart : .atDocumentEnd
            let wkScript = WKUserScript(
                source: script.executableSource(),
                injectionTime: wkInjectionTime,
                forMainFrameOnly: script.config.forMainFrameOnly
            )
            userContentController.addUserScript(wkScript)
        }
        configuration.userContentController = userContentController
        if !userScripts.isEmpty {
            BgmSourceModule.logger.i(
                "[\(session.package.manifest.packageName)] Loaded \(userScripts.count) WebView user script(s) for stage '\(stage.rawValue)'"
            )
        }

        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = action.headers.first {
            $0.key.caseInsensitiveCompare("User-Agent") == .orderedSame
        }?.value ?? session.package.manifest.userAgent ?? BgmSourceParser.defaultUserAgent
        webView.translatesAutoresizingMaskIntoConstraints = false
        progressView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        view.addSubview(progressView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            progressView.topAnchor.constraint(equalTo: webView.topAnchor),
            progressView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .refresh, target: self, action: #selector(reload)
        )
        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
            self?.progressView.progress = Float(webView.estimatedProgress)
            self?.progressView.isHidden = webView.estimatedProgress >= 1
        }
        seedCookiesAndLoad()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if navigationController?.viewControllers.contains(where: { $0 === self }) != true
            || navigationController?.isBeingDismissed == true {
            hasLeft = true
            saveCookies()
            webView.stopLoading()
            // Release the media document when leaving playback, including streams playing inline.
            webView.loadHTMLString("", baseURL: nil)
        }
    }

    private func seedCookiesAndLoad() {
        let cookies = session.store.cookies().compactMap { $0.toHTTPCookie(fallbackURL: action.url) }
        let group = DispatchGroup()
        for cookie in cookies {
            group.enter()
            webView.configuration.websiteDataStore.httpCookieStore.setCookie(cookie) {
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            self?.loadOriginalRequest()
        }
    }

    @objc private func closeModal() {
        hasLeft = true
        saveCookies()
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
        dismiss(animated: true)
    }

    private func loadOriginalRequest() {
        guard !hasLeft else { return }
        guard let scheme = action.url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            BgmSourceModule.logger.w("Blocked unsupported URL scheme in source WebView: \(action.url.absoluteString)")
            progressView.isHidden = true
            let alert = UIAlertController(
                title: "无法打开链接",
                message: "该搜索源返回了不支持的网页链接。",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "好", style: .default))
            present(alert, animated: true)
            return
        }
        var request = action.urlRequest
        if request.value(forHTTPHeaderField: "Cookie") == nil,
           let cookies = session.store.cookieHeader(for: action.url) {
            request.setValue(cookies, forHTTPHeaderField: "Cookie")
        }
        BgmSourceModule.logger.v("Loading source browser URL (stage=\(stage.rawValue)): \(action.url.absoluteString)")
        webView.load(request)
    }

    @objc private func reload() {
        if webView.url != nil {
            webView.reload()
        } else {
            loadOriginalRequest()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !hasLeft else { return }
        saveCookies()
    }

    private func saveCookies() {
        let store = session.store
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
            try? store.saveHTTPCookies(cookies)
        }
    }

    /// The watch screen waits for this snapshot before it resumes native source operations.
    func flushCookies() async {
        guard isViewLoaded else { return }
        let store = session.store
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                try? store.saveHTTPCookies(cookies)
                continuation.resume()
            }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let scheme = navigationAction.request.url?.scheme?.lowercased()
        decisionHandler(["http", "https", "about", "blob"].contains(scheme ?? "") ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil,
           let scheme = navigationAction.request.url?.scheme?.lowercased(),
           ["http", "https"].contains(scheme) {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        showError(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        showError(error)
    }

    private func showError(_ error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        BgmSourceModule.logger.e("Source browser navigation failed (\(action.url.absoluteString))", error: error)
        guard presentedViewController == nil,
              navigationController?.topViewController === self else { return }
        progressView.isHidden = true
        let alert = UIAlertController(title: "打开页面失败", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "重试", style: .default) { [weak self] _ in self?.reload() })
        present(alert, animated: true)
    }
}
#endif
