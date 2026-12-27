import Foundation
#if canImport(UIKit)
import UIKit
#endif
#if canImport(WebKit)
import WebKit
#endif

/// Native parsing entry stage that may request execution inside a headless WebView.
public enum SourceHeadlessWebViewStage: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case search
    case episodes
    case video

    /// User-facing Chinese label for the parsing stage.
    public var displayName: String {
        switch self {
        case .search: return "搜索结果解析"
        case .episodes: return "剧集解析"
        case .video: return "获取视频链接"
        }
    }
}

/// Persisted per-module user decision for headless WebView invocations.
public enum SourceHeadlessWebViewAuthorization: String, Codable, Equatable, Sendable {
    case notDetermined
    case allowed
    case denied
}

/// Metadata passed to the authorization handler on a module's first headless WebView request.
public struct SourceHeadlessWebViewAuthorizationPrompt: Equatable, Sendable {
    public let packageName: String
    public let sourceName: String
    public let stage: SourceHeadlessWebViewStage
    public let targetURL: URL

    public init(
        packageName: String,
        sourceName: String,
        stage: SourceHeadlessWebViewStage,
        targetURL: URL
    ) {
        self.packageName = packageName
        self.sourceName = sourceName
        self.stage = stage
        self.targetURL = targetURL
    }
}

/// Outcome returned by an authorization prompt.
public enum SourceHeadlessWebViewAuthorizationDecision: Equatable, Sendable {
    /// User allowed headless WebView usage (persisted as `.allowed`).
    case allow
    /// User denied headless WebView usage (persisted as `.denied`).
    case deny
    /// No interactive presenter was available (not persisted; treated as unapproved for this call).
    case unavailable
}

/// Custom hook used to ask the user for headless WebView permission (defaults to a UIKit alert).
public typealias SourceHeadlessWebViewAuthorizationHandler =
    @Sendable (SourceHeadlessWebViewAuthorizationPrompt) async -> SourceHeadlessWebViewAuthorizationDecision

/// Explicit callback interface and data contract exposed by the parser to the headless WebView.
public struct SourceHeadlessWebViewContract: Codable, Equatable, Sendable {
    public let version: String
    public let stage: SourceHeadlessWebViewStage
    public let bridgeGlobal: String
    public let resolveMethod: String
    public let genericResolveMethod: String
    public let rejectMethod: String
    public let resultType: String
    public let payloadSchema: SourceValue

    public init(
        version: String = BgmSourceParser.version,
        stage: SourceHeadlessWebViewStage,
        bridgeGlobal: String = "__bgmParser",
        resolveMethod: String,
        genericResolveMethod: String = "resolve",
        rejectMethod: String = "reject",
        resultType: String,
        payloadSchema: SourceValue
    ) {
        self.version = version
        self.stage = stage
        self.bridgeGlobal = bridgeGlobal
        self.resolveMethod = resolveMethod
        self.genericResolveMethod = genericResolveMethod
        self.rejectMethod = rejectMethod
        self.resultType = resultType
        self.payloadSchema = payloadSchema
    }

    /// Returns the canonical parser-to-WebView callback contract for `stage`.
    public static func standard(for stage: SourceHeadlessWebViewStage) -> SourceHeadlessWebViewContract {
        switch stage {
        case .search:
            return SourceHeadlessWebViewContract(
                stage: .search,
                resolveMethod: "resolveSearch",
                resultType: "SearchResult",
                payloadSchema: .object([
                    "oneOf": .array([
                        .object([
                            "type": .string("array"),
                            "items": .object([
                                "type": .string("object"),
                                "required": .array([.string("title"), .string("detailUrl")]),
                                "properties": .object([
                                    "title": .string("String (non-empty)"),
                                    "detailUrl": .string("String (absolute or relative URL; aliases: detailURL, url)"),
                                ]),
                            ]),
                        ]),
                        .object([
                            "type": .string("object"),
                            "properties": .object([
                                "items": .string("Array<{ title: String, detailUrl: String }> (alias: results)"),
                                "message": .string("String (optional custom empty/error message; aliases: error, emptyMessage)"),
                            ]),
                        ]),
                    ]),
                ])
            )

        case .episodes:
            return SourceHeadlessWebViewContract(
                stage: .episodes,
                resolveMethod: "resolveEpisodes",
                resultType: "EpisodeCatalog",
                payloadSchema: .object([
                    "oneOf": .array([
                        .object([
                            "type": .string("object"),
                            "required": .array([.string("lines")]),
                            "description": .string("{ lines: [{ name?: String, groups?: [{ name?: String, episodes: Episode[] }], episodes?: Episode[] }] } (alias: routes)"),
                        ]),
                        .object([
                            "type": .string("object"),
                            "required": .array([.string("groups")]),
                            "description": .string("{ groups: [{ name?: String, episodes: Episode[] }] }"),
                        ]),
                        .object([
                            "type": .string("object"),
                            "required": .array([.string("episodes")]),
                            "description": .string("{ episodes: Episode[] }"),
                        ]),
                        .object([
                            "type": .string("array"),
                            "description": .string("Episode[] where Episode is { title: String (alias: name), playPageUrl: String (aliases: playPageURL, url) }"),
                        ]),
                    ]),
                ])
            )

        case .video:
            return SourceHeadlessWebViewContract(
                stage: .video,
                resolveMethod: "resolveVideo",
                resultType: "VideoStream",
                payloadSchema: .object([
                    "oneOf": .array([
                        .object([
                            "type": .string("string"),
                            "description": .string("Direct playable video URL (absolute or relative to final frame URL)"),
                        ]),
                        .object([
                            "type": .string("object"),
                            "required": .array([.string("url")]),
                            "properties": .object([
                                "url": .string("String (playable URL; aliases: videoUrl, videoURL)"),
                                "headers": .string("Object<{ [name: String]: String }> (optional playback HTTP headers)"),
                            ]),
                        ]),
                    ]),
                ])
            )
        }
    }

    /// Serializes this contract to a `SourceValue` for exposure to both native JS and WebView scripts.
    public func toSourceValue() -> SourceValue {
        .object([
            "version": .string(version),
            "stage": .string(stage.rawValue),
            "bridgeGlobal": .string(bridgeGlobal),
            "resolveMethod": .string(resolveMethod),
            "genericResolveMethod": .string(genericResolveMethod),
            "rejectMethod": .string(rejectMethod),
            "resultType": .string(resultType),
            "payloadSchema": payloadSchema,
        ])
    }
}

/// Complete instruction descriptor for launching a headless WebView execution.
public struct SourceHeadlessWebViewRequest: Equatable, Sendable {
    public let packageName: String
    public let sourceName: String
    public let stage: SourceHeadlessWebViewStage
    public let url: URL
    public let method: SourceHTTPMethod
    public let headers: [String: String]
    public let body: Data?
    public let htmlString: String?
    public let userAgent: String
    public let scriptSource: String
    public let scriptLabel: String
    public let injectionTime: SourceWebViewScriptInjectionTime
    public let forMainFrameOnly: Bool
    public let timeoutInterval: TimeInterval
    public let arguments: SourceValue
    public let contract: SourceHeadlessWebViewContract

    public init(
        packageName: String,
        sourceName: String,
        stage: SourceHeadlessWebViewStage,
        url: URL,
        method: SourceHTTPMethod = .get,
        headers: [String: String] = [:],
        body: Data? = nil,
        htmlString: String? = nil,
        userAgent: String,
        scriptSource: String,
        scriptLabel: String = "inline.js",
        injectionTime: SourceWebViewScriptInjectionTime = .documentEnd,
        forMainFrameOnly: Bool = false,
        timeoutInterval: TimeInterval = 30.0,
        arguments: SourceValue = .null,
        contract: SourceHeadlessWebViewContract? = nil
    ) {
        self.packageName = packageName
        self.sourceName = sourceName
        self.stage = stage
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.htmlString = htmlString
        self.userAgent = userAgent
        self.scriptSource = scriptSource
        self.scriptLabel = scriptLabel
        self.injectionTime = injectionTime
        self.forMainFrameOnly = forMainFrameOnly
        self.timeoutInterval = timeoutInterval
        self.arguments = arguments
        self.contract = contract ?? SourceHeadlessWebViewContract.standard(for: stage)
    }
}

/// Structured outcome reported back from a headless WebView execution.
public enum SourceHeadlessWebViewOutput: Equatable, Sendable {
    case resolved(value: SourceValue, finalURL: URL)
    case cookieVerificationRequested(reason: String?)
    case searchFailed(message: String)
}

/// Execution backend that runs a `SourceHeadlessWebViewRequest` and returns its structured result.
public protocol SourceHeadlessWebViewExecutor: Sendable {
    func execute(
        _ request: SourceHeadlessWebViewRequest,
        store: SourcePersistentStore
    ) async throws -> SourceHeadlessWebViewOutput
}

// MARK: - Serialized Authorization Coordinator

/// Coordinates per-module first-time user authorization prompts so only one prompt runs at a time.
actor SourceHeadlessWebViewAuthorizationCoordinator {
    static let shared = SourceHeadlessWebViewAuthorizationCoordinator()

    func requestAuthorization(
        prompt: SourceHeadlessWebViewAuthorizationPrompt,
        store: SourcePersistentStore,
        customHandler: SourceHeadlessWebViewAuthorizationHandler?
    ) async -> (approved: Bool, status: String) {
        // Re-check persisted state under serialization in case a previous queued prompt already resolved it.
        switch store.headlessWebViewAuthorization() {
        case .allowed:
            return (true, "allowed")
        case .denied:
            return (false, "denied")
        case .notDetermined:
            break
        }

        let decision: SourceHeadlessWebViewAuthorizationDecision
        if let customHandler {
            decision = await customHandler(prompt)
        } else {
            decision = await Self.presentDefaultPrompt(prompt)
        }

        switch decision {
        case .allow:
            do {
                try store.setHeadlessWebViewAuthorization(.allowed)
            } catch {
                BgmSourceParser.logger.e(
                    "[\(prompt.packageName)] Failed to persist headless WebView allow decision",
                    error: error
                )
            }
            BgmSourceParser.logger.i(
                "[\(prompt.packageName)] User allowed headless WebView (stage=\(prompt.stage.rawValue))"
            )
            return (true, "allowed")

        case .deny:
            do {
                try store.setHeadlessWebViewAuthorization(.denied)
            } catch {
                BgmSourceParser.logger.e(
                    "[\(prompt.packageName)] Failed to persist headless WebView deny decision",
                    error: error
                )
            }
            BgmSourceParser.logger.i(
                "[\(prompt.packageName)] User denied headless WebView (stage=\(prompt.stage.rawValue))"
            )
            return (false, "denied")

        case .unavailable:
            BgmSourceParser.logger.w(
                "[\(prompt.packageName)] No active presenter available for headless WebView authorization prompt (stage=\(prompt.stage.rawValue))"
            )
            return (false, "unavailable")
        }
    }

    @MainActor
    private static func presentDefaultPrompt(
        _ prompt: SourceHeadlessWebViewAuthorizationPrompt
    ) async -> SourceHeadlessWebViewAuthorizationDecision {
        #if canImport(UIKit)
        guard let presenter = findTopMostViewController() else {
            return .unavailable
        }
        return await withCheckedContinuation { continuation in
            var didResume = false
            let finish: (SourceHeadlessWebViewAuthorizationDecision) -> Void = { decision in
                guard !didResume else { return }
                didResume = true
                continuation.resume(returning: decision)
            }

            let alert = UIAlertController(
                title: "“\(prompt.sourceName)”想使用“浏览器”",
                message: "使用“浏览器”可解析更多搜索结果和视频，但可能会增加耗电。",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "拒绝", style: .cancel) { _ in
                finish(.deny)
            })
            alert.addAction(UIAlertAction(title: "允许", style: .default) { _ in
                finish(.allow)
            })
            presenter.present(alert, animated: true)
        }
        #else
        return .unavailable
        #endif
    }

    #if canImport(UIKit)
    @MainActor
    private static func findTopMostViewController() -> UIViewController? {
        let windowScenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let activeScene = windowScenes.first { $0.activationState == .foregroundActive }
            ?? windowScenes.first { $0.activationState == .foregroundInactive }
            ?? windowScenes.first
        guard let scene = activeScene else {
            return nil
        }

        let candidateWindow = scene.windows.first { $0.isKeyWindow && $0.rootViewController != nil }
            ?? scene.windows.first { $0.windowLevel == .normal && $0.rootViewController != nil }
            ?? scene.windows.first { $0.rootViewController != nil }
        guard var current = candidateWindow?.rootViewController else {
            return nil
        }

        while let presented = current.presentedViewController, !presented.isBeingDismissed {
            current = presented
        }
        return current
    }
    #endif
}

// MARK: - Default WKWebView Executor

/// Default headless browser runner backed by an offscreen `WKWebView` with an isolated
/// non-persistent data store, automatic cookie seeding/sync-back, and full nested `<iframe>` support.
public final class WKSourceHeadlessWebViewExecutor: SourceHeadlessWebViewExecutor {
    public init() {}

    public func execute(
        _ request: SourceHeadlessWebViewRequest,
        store: SourcePersistentStore
    ) async throws -> SourceHeadlessWebViewOutput {
        #if canImport(UIKit) && canImport(WebKit)
        let runner = await MainActor.run {
            WKHeadlessRunController(request: request, store: store)
        }
        return try await withTaskCancellationHandler {
            try await runner.run()
        } onCancel: {
            Task { @MainActor in
                runner.cancelFromTask()
            }
        }
        #else
        throw SourceParserError.headlessWebViewExecutionFailed(
            stage: request.stage,
            message: "当前运行环境不支持 WebKit。"
        )
        #endif
    }
}

#if canImport(UIKit) && canImport(WebKit)
@MainActor
private final class WKHeadlessRunController: NSObject, WKNavigationDelegate, WKUIDelegate {
    private static let messageHandlerName = "bgmHeadlessBridge"
    private static let viewportFrame = CGRect(x: 0, y: 0, width: 390, height: 844)

    private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
        weak var owner: WKHeadlessRunController?

        init(owner: WKHeadlessRunController) {
            self.owner = owner
        }

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            owner?.handleBridgeMessage(message)
        }
    }

    private let request: SourceHeadlessWebViewRequest
    private let store: SourcePersistentStore
    private let callbackToken = UUID().uuidString

    private var webView: WKWebView?
    private var mainNavigation: WKNavigation?
    private var timeoutWorkItem: DispatchWorkItem?
    private var continuation: CheckedContinuation<SourceHeadlessWebViewOutput, Error>?
    private var isFinished = false
    private var lastUncaughtScriptError: String?

    init(request: SourceHeadlessWebViewRequest, store: SourcePersistentStore) {
        self.request = request
        self.store = store
        super.init()
    }

    func run() async throws -> SourceHeadlessWebViewOutput {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            self.start()
        }
    }

    func cancelFromTask() {
        complete(with: .failure(CancellationError()), syncCookies: false, clearCookiesFirst: false)
    }

    private func start() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all

        let contentController = WKUserContentController()
        let proxy = WeakScriptMessageHandler(owner: self)
        contentController.add(proxy, contentWorld: .page, name: Self.messageHandlerName)

        let bootstrapScript = WKUserScript(
            source: Self.makeBootstrapJavaScript(request: request, callbackToken: callbackToken),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .page
        )
        contentController.addUserScript(bootstrapScript)

        let wkInjectionTime: WKUserScriptInjectionTime =
            (request.injectionTime == .documentStart) ? .atDocumentStart : .atDocumentEnd
        let moduleScript = WKUserScript(
            source: Self.makeModuleJavaScript(request: request, callbackToken: callbackToken),
            injectionTime: wkInjectionTime,
            forMainFrameOnly: request.forMainFrameOnly,
            in: .page
        )
        contentController.addUserScript(moduleScript)
        config.userContentController = contentController

        let view = WKWebView(frame: Self.viewportFrame, configuration: config)
        view.customUserAgent = request.userAgent
        view.navigationDelegate = self
        view.uiDelegate = self
        self.webView = view

        BgmSourceParser.logger.i(
            "[\(request.packageName)][HeadlessWebView][\(request.stage.rawValue)] Starting headless WebView (url=\(request.url.absoluteString), forMainFrameOnly=\(request.forMainFrameOnly), timeout=\(Int(request.timeoutInterval.rounded()))s)"
        )

        scheduleTimeout()
        seedCookiesAndLoad()
    }

    private func scheduleTimeout() {
        let timeout = max(1.0, request.timeoutInterval)
        let seconds = Int(timeout.rounded())
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isFinished else { return }
            let error: SourceParserError
            if let lastError = self.lastUncaughtScriptError, !lastError.isEmpty {
                error = .headlessWebViewExecutionFailed(
                    stage: self.request.stage,
                    message: "执行超时（最后脚本异常：\(lastError)）"
                )
            } else {
                error = .headlessWebViewTimedOut(stage: self.request.stage, seconds: seconds)
            }
            BgmSourceParser.logger.e(
                "[\(self.request.packageName)][HeadlessWebView][\(self.request.stage.rawValue)] Timed out after \(seconds)s",
                error: error
            )
            self.complete(with: .failure(error), syncCookies: false, clearCookiesFirst: false)
        }
        timeoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: work)
    }

    private func seedCookiesAndLoad() {
        guard let webView, !isFinished else { return }
        let existingCookies = store
            .cookies()
            .compactMap { $0.toHTTPCookie(fallbackURL: request.url) }
        let cookieStore = webView.configuration.websiteDataStore.httpCookieStore

        guard !existingCookies.isEmpty else {
            loadTarget()
            return
        }

        let group = DispatchGroup()
        for cookie in existingCookies {
            group.enter()
            cookieStore.setCookie(cookie) {
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            self?.loadTarget()
        }
    }

    private func loadTarget() {
        guard let webView, !isFinished else { return }
        if let htmlString = request.htmlString {
            mainNavigation = webView.loadHTMLString(htmlString, baseURL: request.url)
            return
        }
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method.rawValue
        for (key, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: key)
        }
        urlRequest.httpBody = request.body
        mainNavigation = webView.load(urlRequest)
    }

    // MARK: - Bridge Message Handling

    private func handleBridgeMessage(_ message: WKScriptMessage) {
        guard !isFinished,
              message.name == Self.messageHandlerName,
              let body = message.body as? [String: Any],
              let token = body["token"] as? String,
              token == callbackToken,
              let action = body["action"] as? String else {
            return
        }

        switch action {
        case "log":
            let level = (body["level"] as? String ?? "log").lowercased()
            let text = body["message"] as? String ?? ""
            let formatted = "[\(request.packageName)][HeadlessWebView][\(request.stage.rawValue)] \(text)"
            switch level {
            case "error":
                BgmSourceParser.logger.e(formatted)
            case "warn", "warning":
                BgmSourceParser.logger.w(formatted)
            case "info":
                BgmSourceParser.logger.i(formatted)
            default:
                BgmSourceParser.logger.v(formatted)
            }

        case "uncaughtError":
            let text = body["message"] as? String ?? "Unknown script error"
            lastUncaughtScriptError = text
            BgmSourceParser.logger.e(
                "[\(request.packageName)][HeadlessWebView][\(request.stage.rawValue)] Uncaught script error: \(text)"
            )

        case "resolve":
            let payloadJSON = body["payloadJSON"] as? String ?? "null"
            let rawFrameURL = body["frameURL"] as? String
            let finalURL = rawFrameURL.flatMap { SourceURLResolver.resolve($0, baseURL: request.url) }
                ?? webView?.url
                ?? request.url
            do {
                let value = try SourceValue.fromJSONString(payloadJSON)
                BgmSourceParser.logger.i(
                    "[\(request.packageName)][HeadlessWebView][\(request.stage.rawValue)] Resolved result from frame=\(finalURL.absoluteString)"
                )
                complete(
                    with: .success(.resolved(value: value, finalURL: finalURL)),
                    syncCookies: true,
                    clearCookiesFirst: false
                )
            } catch {
                let err = SourceParserError.invalidScriptOutput(
                    function: "headlessWebView(\(request.stage.rawValue))",
                    message: "Unable to decode callback JSON: \(error.localizedDescription)"
                )
                complete(with: .failure(err), syncCookies: false, clearCookiesFirst: false)
            }

        case "reject":
            let rawMessage = (body["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let detail = rawMessage.isEmpty ? "无头浏览器脚本主动拒绝了本次解析。" : rawMessage
            let err = SourceParserError.headlessWebViewExecutionFailed(stage: request.stage, message: detail)
            BgmSourceParser.logger.w(
                "[\(request.packageName)][HeadlessWebView][\(request.stage.rawValue)] Rejected: \(detail)"
            )
            complete(with: .failure(err), syncCookies: false, clearCookiesFirst: false)

        case "failSearch":
            let rawMessage = (body["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let detail = rawMessage.isEmpty ? "搜索失败，请重试。" : rawMessage
            BgmSourceParser.logger.w(
                "[\(request.packageName)][HeadlessWebView][\(request.stage.rawValue)] Custom search failure: \(detail)"
            )
            complete(
                with: .success(.searchFailed(message: detail)),
                syncCookies: true,
                clearCookiesFirst: false
            )

        case "requireCookieVerification":
            let rawReason = (body["reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let reason = rawReason.isEmpty ? nil : rawReason
            let invalidate = (body["invalidate"] as? Bool) ?? false
            BgmSourceParser.logger.w(
                "[\(request.packageName)][HeadlessWebView][\(request.stage.rawValue)] Requested cookie verification (invalidate=\(invalidate))"
            )
            complete(
                with: .success(.cookieVerificationRequested(reason: reason)),
                syncCookies: !invalidate,
                clearCookiesFirst: invalidate
            )

        default:
            break
        }
    }

    // MARK: - WKNavigationDelegate & WKUIDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let scheme = navigationAction.request.url?.scheme?.lowercased() ?? ""
        let allowed = ["http", "https", "about", "blob", "data"].contains(scheme)
        decisionHandler(allowed ? .allow : .cancel)
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        nil
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        handleMainNavigationError(navigation, error: error)
    }

    func webView(
        _ webView: WKWebView,
        didFail navigation: WKNavigation!,
        withError error: Error
    ) {
        handleMainNavigationError(navigation, error: error)
    }

    private func handleMainNavigationError(_ navigation: WKNavigation!, error: Error) {
        guard !isFinished, navigation == mainNavigation else { return }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        let err = SourceParserError.headlessWebViewExecutionFailed(
            stage: request.stage,
            message: error.localizedDescription
        )
        BgmSourceParser.logger.e(
            "[\(request.packageName)][HeadlessWebView][\(request.stage.rawValue)] Main frame navigation failed",
            error: err
        )
        complete(with: .failure(err), syncCookies: false, clearCookiesFirst: false)
    }

    // MARK: - Completion & Cleanup

    private func complete(
        with result: Result<SourceHeadlessWebViewOutput, Error>,
        syncCookies: Bool,
        clearCookiesFirst: Bool
    ) {
        guard !isFinished else { return }
        isFinished = true
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil

        let capturedWebView = webView
        let storeRef = store
        let finishAfterCookies = { [weak self] in
            guard let self else { return }
            self.teardownWebView(capturedWebView)
            let cont = self.continuation
            self.continuation = nil
            cont?.resume(with: result)
        }

        if clearCookiesFirst {
            try? storeRef.clearCookies()
        }

        if syncCookies, let cookieStore = capturedWebView?.configuration.websiteDataStore.httpCookieStore {
            cookieStore.getAllCookies { cookies in
                if !cookies.isEmpty {
                    try? storeRef.saveHTTPCookies(cookies)
                }
                Task { @MainActor in
                    finishAfterCookies()
                }
            }
        } else {
            finishAfterCookies()
        }
    }

    private func teardownWebView(_ target: WKWebView?) {
        webView = nil
        mainNavigation = nil
        guard let target else { return }
        target.navigationDelegate = nil
        target.uiDelegate = nil
        target.stopLoading()
        let controller = target.configuration.userContentController
        controller.removeAllUserScripts()
        controller.removeScriptMessageHandler(forName: Self.messageHandlerName, contentWorld: .page)
        target.loadHTMLString("", baseURL: nil)
    }

    // MARK: - Injected JavaScript Builders

    private static func makeBootstrapJavaScript(
        request: SourceHeadlessWebViewRequest,
        callbackToken: String
    ) -> String {
        let tokenJSON = jsonStringLiteral(callbackToken)
        let versionJSON = jsonStringLiteral(BgmSourceParser.version)
        let stageJSON = jsonStringLiteral(request.stage.rawValue)
        let argsJSON = jsonStringLiteral((try? request.arguments.toJSONString()) ?? "null")
        let contractJSON = jsonStringLiteral((try? request.contract.toSourceValue().toJSONString()) ?? "{}")
        let handlerName = Self.messageHandlerName

        return """
        (function() {
            if (window.__bgmParser) {
                return;
            }
            var __bgmToken = \(tokenJSON);
            var __bgmStage = \(stageJSON);
            var __bgmVersion = \(versionJSON);
            var __bgmArgsRaw = \(argsJSON);
            var __bgmContractRaw = \(contractJSON);
            var __bgmPost = null;
            try {
                if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(handlerName)) {
                    var __h = window.webkit.messageHandlers.\(handlerName);
                    __bgmPost = __h.postMessage.bind(__h);
                }
            } catch (_) {}

            function send(payload) {
                if (!__bgmPost) return;
                try {
                    payload.token = __bgmToken;
                    __bgmPost(payload);
                } catch (_) {}
            }

            // Silence programmatic media playback inside headless WebView sessions.
            try {
                if (typeof HTMLMediaElement !== 'undefined' && HTMLMediaElement.prototype && HTMLMediaElement.prototype.play) {
                    var __origPlay = HTMLMediaElement.prototype.play;
                    HTMLMediaElement.prototype.play = function() {
                        try { this.muted = true; this.volume = 0; } catch (_) {}
                        return __origPlay.apply(this, arguments);
                    };
                }
            } catch (_) {}

            function formatError(error) {
                var msg = String(error);
                var stack = error && error.stack;
                return stack ? msg + '\\n' + String(stack) : msg;
            }

            function formatValue(item) {
                try {
                    if (typeof item === 'string') return item;
                    if (item instanceof Error) return formatError(item);
                    var seen = [];
                    var json = JSON.stringify(item, function(k, v) {
                        if (typeof v === 'bigint') return String(v) + 'n';
                        if (v instanceof Error) return formatError(v);
                        if (v === null || typeof v !== 'object') return v;
                        while (seen.length && seen[seen.length - 1] !== this) seen.pop();
                        if (seen.indexOf(v) >= 0) return '[Circular]';
                        seen.push(v);
                        return v;
                    });
                    return json === undefined ? String(item) : json;
                } catch (_) {
                    try { return String(item); } catch (_) { return '[Unprintable]'; }
                }
            }

            function formatArgs(list) {
                var out = [];
                for (var i = 0; i < list.length; i++) {
                    out.push(formatValue(list[i]));
                }
                return out.join(' ');
            }

            function currentFrameUrl() {
                try {
                    return String((window.location && window.location.href) || '');
                } catch (_) {
                    return '';
                }
            }

            var __isMainFrame = true;
            try {
                __isMainFrame = (window === window.top);
            } catch (_) {
                __isMainFrame = false;
            }

            var __parsedArgs = null;
            try { __parsedArgs = JSON.parse(__bgmArgsRaw); } catch (_) {}
            var __parsedContract = {};
            try { __parsedContract = JSON.parse(__bgmContractRaw); } catch (_) {}

            function safeResolve(value) {
                var json = 'null';
                try {
                    json = (value === undefined) ? 'null' : JSON.stringify(value);
                    if (json === undefined) json = 'null';
                } catch (e) {
                    send({ action: 'reject', message: 'Failed to serialize headless WebView result: ' + formatError(e) });
                    return;
                }
                send({
                    action: 'resolve',
                    payloadJSON: json,
                    frameURL: currentFrameUrl()
                });
            }

            function ensureStage(expected) {
                if (__bgmStage !== expected) {
                    var msg = 'Contract stage mismatch: expected ' + expected + ', current stage is ' + __bgmStage;
                    send({ action: 'reject', message: msg });
                    throw new Error(msg);
                }
            }

            function broadcastToChildFrames(win, envelope) {
                try {
                    win.postMessage(envelope, '*');
                } catch (_) {}
                try {
                    var frames = win.frames;
                    if (!frames) return;
                    for (var i = 0; i < frames.length; i++) {
                        broadcastToChildFrames(frames[i], envelope);
                    }
                } catch (_) {}
            }

            var bridge = {
                version: __bgmVersion,
                stage: __bgmStage,
                isMainFrame: __isMainFrame,
                args: __parsedArgs,
                contract: Object.freeze(__parsedContract),
                resolve: function(result) {
                    safeResolve(result);
                },
                resolveSearch: function(result) {
                    ensureStage('search');
                    safeResolve(result);
                },
                resolveEpisodes: function(result) {
                    ensureStage('episodes');
                    safeResolve(result);
                },
                resolveVideo: function(result) {
                    ensureStage('video');
                    safeResolve(result);
                },
                reject: function(errorOrMessage) {
                    var msg = (errorOrMessage instanceof Error) ? formatError(errorOrMessage) : String(errorOrMessage === undefined ? '' : errorOrMessage);
                    send({ action: 'reject', message: msg });
                },
                failSearch: function(message) {
                    send({ action: 'failSearch', message: String(message === undefined ? '' : message) });
                },
                requireCookieVerification: function(reason) {
                    send({ action: 'requireCookieVerification', reason: String(reason === undefined ? '' : reason), invalidate: false });
                },
                invalidateCookiesAndRequireVerification: function(reason) {
                    send({ action: 'requireCookieVerification', reason: String(reason === undefined ? '' : reason), invalidate: true });
                },
                log: function(level) {
                    var rest = Array.prototype.slice.call(arguments, 1);
                    send({ action: 'log', level: String(level || 'log'), message: formatArgs(rest) });
                },
                broadcastToFrames: function(data) {
                    var envelope = { __bgmFrameBroadcast: true, fromMainFrame: __isMainFrame, data: data };
                    var root = window;
                    try { if (window.top) root = window.top; } catch (_) {}
                    broadcastToChildFrames(root, envelope);
                },
                onFrameMessage: function(callback) {
                    if (typeof callback !== 'function') return function() {};
                    var listener = function(event) {
                        var payload = event && event.data;
                        if (payload && payload.__bgmFrameBroadcast === true) {
                            try { callback(payload.data, event); } catch (_) {}
                        }
                    };
                    window.addEventListener('message', listener, false);
                    return function() { window.removeEventListener('message', listener, false); };
                }
            };
            Object.defineProperty(bridge, 'frameUrl', {
                enumerable: true,
                configurable: false,
                get: currentFrameUrl
            });
            Object.freeze(bridge);

            Object.defineProperty(window, '__bgmParser', {
                value: bridge,
                writable: false,
                configurable: false,
                enumerable: true
            });
            if (typeof window.bgmParser === 'undefined') {
                Object.defineProperty(window, 'bgmParser', {
                    value: bridge,
                    writable: false,
                    configurable: false,
                    enumerable: true
                });
            }

            // Tee console output into the parser logger while preserving original console behavior.
            try {
                if (window.console) {
                    ['log', 'debug', 'info', 'warn', 'error'].forEach(function(level) {
                        var orig = window.console[level];
                        window.console[level] = function() {
                            send({ action: 'log', level: level, message: formatArgs(arguments) });
                            if (typeof orig === 'function') {
                                return orig.apply(window.console, arguments);
                            }
                        };
                    });
                }
            } catch (_) {}

            window.addEventListener('error', function(event) {
                var detail = (event && event.error) ? formatError(event.error) : String((event && event.message) || 'Unknown error');
                send({ action: 'uncaughtError', message: detail });
            }, true);
            window.addEventListener('unhandledrejection', function(event) {
                var reason = event && event.reason;
                var detail = (reason instanceof Error) ? formatError(reason) : formatValue(reason);
                send({ action: 'uncaughtError', message: 'UnhandledPromiseRejection: ' + detail });
            }, true);
        })();
        """
    }

    private static func makeModuleJavaScript(
        request: SourceHeadlessWebViewRequest,
        callbackToken: String
    ) -> String {
        let tokenJSON = jsonStringLiteral(callbackToken)
        let handlerName = Self.messageHandlerName
        let sourceTag = "//# sourceURL=bgm-headless://\(request.packageName)/\(request.scriptLabel)"

        return """
        (function() {
            var __bgmErrPost = null;
            try {
                if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(handlerName)) {
                    var __h = window.webkit.messageHandlers.\(handlerName);
                    __bgmErrPost = __h.postMessage.bind(__h);
                }
            } catch (_) {}
            try {
                (function() {
        \(request.scriptSource)
                })();
            } catch (__bgmErr) {
                var __msg = String(__bgmErr) + ((__bgmErr && __bgmErr.stack) ? ('\\n' + String(__bgmErr.stack)) : '');
                if (__bgmErrPost) {
                    try { __bgmErrPost({ token: \(tokenJSON), action: 'uncaughtError', message: __msg }); } catch (_) {}
                }
            }
        })();
        \(sourceTag)
        """
    }

    private static func jsonStringLiteral(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let json = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return json
    }
}
#endif
