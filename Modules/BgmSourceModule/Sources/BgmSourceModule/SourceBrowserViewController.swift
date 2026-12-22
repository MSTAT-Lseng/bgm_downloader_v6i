#if canImport(UIKit) && canImport(WebKit)
import BgmSourceParser
import UIKit
import WebKit

/// Loads source requests and playable URLs in an in-app WebView backed by the global persistent
/// WebView data store (isolated from `SourcePersistentStore` and other in-app requests), with custom
/// headers and module-provided WebView user scripts (ad-blocking, page beautification, etc.).
final class SourceBrowserViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
        weak var target: SourceBrowserViewController?
        let dataStore: SourceWebViewDataStore

        init(target: SourceBrowserViewController, dataStore: SourceWebViewDataStore) {
            self.target = target
            self.dataStore = dataStore
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if let target {
                Task { @MainActor [weak target] in
                    target?.handleSessionStorageMessage(message)
                }
                return
            }
            guard let body = message.body as? [String: Any],
                  let type = body["type"] as? String,
                  type == "save",
                  let origin = body["origin"] as? String,
                  SourceWebViewDataStore.isSupportedOrigin(origin),
                  let entries = body["entries"] as? [String: String],
                  !entries.isEmpty else {
                return
            }
            let dataStore = self.dataStore
            Task { @MainActor in
                dataStore.saveSessionStorage(entries, forOrigin: origin)
            }
        }
    }

    private let action: SourceBrowserNavigationAction
    private let session: SourceParserSession
    private let stage: SourceWebViewFallbackStage
    private let dataStore: SourceWebViewDataStore
    private var webView: WKWebView!
    private var moduleUserScripts: [WKUserScript] = []
    private var hydratedOrigins: Set<String> = []
    private let progressBar = WebViewProgressBar()
    private var progressObservation: NSKeyValueObservation?
    private var hasLeft = false

    private var progressView: UIProgressView { progressBar.progressView }

    init(
        action: SourceBrowserNavigationAction,
        session: SourceParserSession,
        stage: SourceWebViewFallbackStage,
        dataStore: SourceWebViewDataStore = .shared
    ) {
        self.action = action
        self.session = session
        self.stage = stage
        self.dataStore = dataStore
        super.init(nibName: nil, bundle: nil)
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        progressObservation?.invalidate()
        NotificationCenter.default.removeObserver(self)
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
        configuration.websiteDataStore = dataStore.websiteDataStore
        configuration.allowsInlineMediaPlayback = false
        if #available(iOS 15.4, *) {
            configuration.preferences.isElementFullscreenEnabled = true
        }

        let userContentController = WKUserContentController()
        let userScripts = session.webViewUserScripts(for: stage)
        moduleUserScripts = userScripts.map { script in
            let wkInjectionTime: WKUserScriptInjectionTime =
                (script.config.injectionTime == .documentStart) ? .atDocumentStart : .atDocumentEnd
            return WKUserScript(
                source: script.executableSource(),
                injectionTime: wkInjectionTime,
                forMainFrameOnly: script.config.forMainFrameOnly
            )
        }
        let messageHandler = WeakScriptMessageHandler(target: self, dataStore: dataStore)
        userContentController.add(
            messageHandler,
            contentWorld: .defaultClient,
            name: SourceWebViewDataStore.sessionStorageMessageHandlerName
        )
        configuration.userContentController = userContentController
        installUserScripts(on: userContentController)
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
            let progress = webView.estimatedProgress
            guard progress < 1 else { return }
            self?.progressBar.update(progress)
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
        loadOriginalRequest()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if navigationController?.viewControllers.contains(where: { $0 === self }) != true
            || navigationController?.isBeingDismissed == true {
            leaveAndCleanup()
        }
    }

    @objc private func closeModal() {
        leaveAndCleanup()
        dismiss(animated: true)
    }

    @objc private func handleWillResignActive() {
        captureMainFrameSessionStorage()
    }

    private func installUserScripts(on userContentController: WKUserContentController) {
        userContentController.removeAllUserScripts()
        for script in moduleUserScripts {
            userContentController.addUserScript(script)
        }
        userContentController.addUserScript(
            dataStore.makeSessionStorageUserScript(excludingHydratedOrigins: hydratedOrigins)
        )
    }

    private func handleSessionStorageMessage(_ message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String,
              let origin = body["origin"] as? String,
              SourceWebViewDataStore.isSupportedOrigin(origin) else {
            return
        }
        switch type {
        case "hydrated":
            if hydratedOrigins.insert(origin).inserted, isViewLoaded {
                installUserScripts(on: webView.configuration.userContentController)
            }
        case "save":
            guard let entries = body["entries"] as? [String: String] else { return }
            if !entries.isEmpty || hydratedOrigins.contains(origin) {
                dataStore.saveSessionStorage(entries, forOrigin: origin)
            }
        default:
            break
        }
    }

    private func captureMainFrameSessionStorage(
        in targetWebView: WKWebView? = nil,
        completion: (() -> Void)? = nil
    ) {
        guard let targetWebView = targetWebView ?? webView else {
            completion?()
            return
        }
        let dataStore = self.dataStore
        let hydratedOrigins = self.hydratedOrigins
        targetWebView.evaluateJavaScript(
            SourceWebViewDataStore.sessionStorageCaptureScript,
            in: nil,
            in: .defaultClient
        ) { result in
            if case .success(let value) = result,
               let payload = value as? [String: Any],
               let origin = payload["origin"] as? String,
               SourceWebViewDataStore.isSupportedOrigin(origin),
               let entries = payload["entries"] as? [String: String],
               !entries.isEmpty || hydratedOrigins.contains(origin) {
                dataStore.saveSessionStorage(entries, forOrigin: origin)
            }
            completion?()
        }
    }

    private func leaveAndCleanup() {
        guard !hasLeft else { return }
        hasLeft = true
        NotificationCenter.default.removeObserver(self, name: UIApplication.willResignActiveNotification, object: nil)
        let capturedWebView = webView
        captureMainFrameSessionStorage(in: capturedWebView) {
            capturedWebView?.stopLoading()
            // Release the media document when leaving playback, including streams playing inline.
            capturedWebView?.loadHTMLString("", baseURL: nil)
        }
    }

    private func loadOriginalRequest() {
        guard !hasLeft else { return }
        guard let scheme = action.url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            BgmSourceModule.logger.w("Blocked unsupported URL scheme in source WebView: \(action.url.absoluteString)")
            progressBar.hide()
            let alert = UIAlertController(
                title: "无法打开链接",
                message: "该搜索源返回了不支持的网页链接。",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "好", style: .default))
            present(alert, animated: true)
            return
        }
        let request = action.urlRequest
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

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard !hasLeft else { return }
        progressBar.start()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !hasLeft else { return }
        progressBar.finish()
        captureMainFrameSessionStorage()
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
        progressBar.hide()
        let alert = UIAlertController(title: "打开页面失败", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "重试", style: .default) { [weak self] _ in self?.reload() })
        present(alert, animated: true)
    }
}
#endif
