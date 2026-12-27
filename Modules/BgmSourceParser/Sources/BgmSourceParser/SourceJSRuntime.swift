import CryptoKit
import Foundation
import JavaScriptCore

/// Runtime limits and diagnostic callbacks for `SourceJSRuntime`.
public struct SourceJSRuntimeConfiguration: Sendable {
    /// Maximum number of follow-up HTTP requests a single script invocation may perform.
    public var maxHTTPRequestsPerExecution: Int

    /// Default timeout (in seconds) for `http.*` calls initiated by JavaScript.
    public var defaultRequestTimeout: TimeInterval

    /// Default timeout (in seconds) for headless WebView executions requested by JavaScript.
    public var defaultHeadlessWebViewTimeout: TimeInterval

    /// Optional custom handler for presenting the per-module first-time headless WebView authorization prompt.
    /// Defaults to a native UIKit `UIAlertController` when `nil`.
    public var headlessWebViewAuthorizer: SourceHeadlessWebViewAuthorizationHandler?

    /// Optional custom headless WebView executor backend.
    /// Defaults to `WKSourceHeadlessWebViewExecutor` when `nil`.
    public var headlessWebViewExecutor: (any SourceHeadlessWebViewExecutor)?

    /// Optional observer for `console.log` / `debug` / `info` / `warn` / `error` messages.
    /// Messages are also persisted to the application's log store without configuring this callback.
    public var onConsoleLog: (@Sendable (_ level: String, _ message: String) -> Void)?

    public init(
        maxHTTPRequestsPerExecution: Int = 25,
        defaultRequestTimeout: TimeInterval = 20.0,
        defaultHeadlessWebViewTimeout: TimeInterval = 30.0,
        headlessWebViewAuthorizer: SourceHeadlessWebViewAuthorizationHandler? = nil,
        headlessWebViewExecutor: (any SourceHeadlessWebViewExecutor)? = nil,
        onConsoleLog: (@Sendable (_ level: String, _ message: String) -> Void)? = nil
    ) {
        self.maxHTTPRequestsPerExecution = maxHTTPRequestsPerExecution
        self.defaultRequestTimeout = defaultRequestTimeout
        self.defaultHeadlessWebViewTimeout = defaultHeadlessWebViewTimeout
        self.headlessWebViewAuthorizer = headlessWebViewAuthorizer
        self.headlessWebViewExecutor = headlessWebViewExecutor
        self.onConsoleLog = onConsoleLog
    }
}

/// Active native parsing stage context passed into `SourceJSRuntime` invocations.
struct SourceJSStageContext: Sendable {
    let stage: SourceHeadlessWebViewStage
    let defaultAction: SourceBrowserNavigationAction
}

/// Outcome of calling a JavaScript function inside `SourceJSRuntime`.
enum SourceJSExecutionResult: Sendable {
    case value(SourceValue)
    case cookieVerificationRequested(reason: String?)
    case searchFailed(message: String)
    case headlessWebViewRequested(SourceHeadlessWebViewRequest)
}

/// Isolated `JavaScriptCore` execution engine for search source scripts.
///
/// Each invocation runs in a fresh `JSContext` on a background queue with:
/// - `html`: CSS selector DOM parsing powered by `SwiftSoup`
/// - `http`: Follow-up HTTP client (`request`, `get`, `post`) sharing the module's User-Agent and cookie jar
/// - `storage` & `cookies`: Thread-safe persistent storage shared across all features of the module
/// - `codec` & `atob`/`btoa`: Base64, Hex, URL encoding, MD5, SHA-1, SHA-256, HMAC-SHA256
/// - `url`: Relative URL resolution and query string utilities
/// - `require`: CommonJS module loader across `.js` files packaged inside the `.zip` archive
/// - `console`: Persistent diagnostic logging visible in Settings
/// - `bgm.requireCookieVerification(reason?)`: Mid-execution cookie challenge trigger
/// - `bgm.failSearch(message)`: Mid-execution custom search failure message trigger
/// - `bgm.requestHeadlessWebView(options)`: User-authorized headless WebView handoff (stops original JS when approved)
final class SourceJSRuntime: @unchecked Sendable {
    private let package: SourcePackage
    private let store: SourcePersistentStore
    private let httpTransport: SourceHTTPTransport
    private let htmlBridgeFactory: SourceHTMLBridgeFactory
    private let configuration: SourceJSRuntimeConfiguration
    private let workerQueue = DispatchQueue(
        label: "m20.bgm.downloader.v5.source-js-runtime",
        qos: .userInitiated
    )

    init(
        package: SourcePackage,
        store: SourcePersistentStore,
        httpTransport: SourceHTTPTransport,
        htmlBridgeFactory: SourceHTMLBridgeFactory,
        configuration: SourceJSRuntimeConfiguration
    ) {
        self.package = package
        self.store = store
        self.httpTransport = httpTransport
        self.htmlBridgeFactory = htmlBridgeFactory
        self.configuration = configuration
    }

    func invoke(
        functionName: String,
        argument: SourceValue,
        effectiveUserAgent: String,
        stageContext: SourceJSStageContext? = nil
    ) async throws -> SourceJSExecutionResult {
        try await withCheckedThrowingContinuation { continuation in
            workerQueue.async {
                do {
                    guard let result = try self.invokeSynchronously(
                        functionName: functionName,
                        argument: argument,
                        effectiveUserAgent: effectiveUserAgent,
                        stageContext: stageContext,
                        requireFunction: true
                    ) else {
                        throw SourceParserError.scriptExecutionFailed(
                            function: functionName,
                            message: "Function '\(functionName)' is not defined in module script."
                        )
                    }
                    continuation.resume(returning: result)
                } catch {
                    BgmSourceParser.logger.e(
                        "[\(self.package.manifest.packageName)][JS][\(functionName)] Script execution failed",
                        error: error
                    )
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Invokes an optional JavaScript hook function if the module has an entry script and defines `functionName`.
    /// Returns `nil` silently when no entry script is loaded or the function is not defined.
    func invokeOptional(
        functionName: String,
        argument: SourceValue,
        effectiveUserAgent: String
    ) async throws -> SourceJSExecutionResult? {
        guard package.entryScriptSource != nil else {
            return nil
        }
        return try await withCheckedThrowingContinuation { continuation in
            workerQueue.async {
                do {
                    let result = try self.invokeSynchronously(
                        functionName: functionName,
                        argument: argument,
                        effectiveUserAgent: effectiveUserAgent,
                        stageContext: nil,
                        requireFunction: false
                    )
                    continuation.resume(returning: result)
                } catch {
                    BgmSourceParser.logger.w(
                        "[\(self.package.manifest.packageName)][JS][\(functionName)] Optional hook failed: \(error.localizedDescription)"
                    )
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Synchronous background execution

    private final class InvocationState {
        var httpRequestCount = 0
        var fatalError: SourceParserError?
        var requestedCookieVerification = false
        var cookieVerificationReason: String?
        var searchFailureMessage: String?
        var headlessWebViewRequest: SourceHeadlessWebViewRequest?

        var isTerminatedByControlSignal: Bool {
            requestedCookieVerification || searchFailureMessage != nil || headlessWebViewRequest != nil
        }

        var controlSignalToken: String {
            if headlessWebViewRequest != nil { return "__BGM_HEADLESS_WEBVIEW_HANDOFF__" }
            if requestedCookieVerification { return "__BGM_COOKIE_VERIFICATION_REQUIRED__" }
            return "__BGM_SEARCH_FAILED__"
        }
    }

    private func invokeSynchronously(
        functionName: String,
        argument: SourceValue,
        effectiveUserAgent: String,
        stageContext: SourceJSStageContext?,
        requireFunction: Bool
    ) throws -> SourceJSExecutionResult? {
        guard let entrySource = package.entryScriptSource else {
            if requireFunction {
                throw SourceParserError.missingScriptFile(package.manifest.scriptPath)
            }
            return nil
        }
        guard let vm = JSVirtualMachine(), let context = JSContext(virtualMachine: vm) else {
            throw SourceParserError.scriptExecutionFailed(
                function: functionName,
                message: "Unable to create JavaScriptCore context."
            )
        }

        let state = InvocationState()
        let htmlSession = htmlBridgeFactory.makeSession()

        var latestJSExceptionMessage: String?
        var isDescribingJSException = false
        context.exceptionHandler = { _, exception in
            // Reading exception properties may execute getters that throw again.
            guard let exception, !isDescribingJSException else { return }
            isDescribingJSException = true
            defer { isDescribingJSException = false }

            var message = exception.toString() ?? "Unknown JavaScript exception"
            if let sourceURL = exception.forProperty("sourceURL"),
               !sourceURL.isUndefined, !sourceURL.isNull,
               let source = sourceURL.toString(), !source.isEmpty {
                message += " (\(source))"
            }
            if let line = exception.forProperty("line")?.toNumber(), line.intValue > 0 {
                message += " (line \(line.intValue))"
            }
            if let stack = exception.forProperty("stack"),
               !stack.isUndefined, !stack.isNull,
               let trace = stack.toString(), !trace.isEmpty {
                message += "\n\(trace)"
            }
            latestJSExceptionMessage = message
        }

        func throwJS(_ context: JSContext, _ message: String) {
            if let err = JSValue(newErrorFromMessage: message, in: context) {
                context.exception = err
            }
        }

        // 1. Install native bridge primitives
        installConsoleBridge(in: context, state: state, functionName: functionName)
        installStorageBridge(in: context, state: state, throwJS: throwJS)
        installCookieBridge(in: context, state: state, throwJS: throwJS)
        installCodecAndURLBridge(in: context)
        installHTMLBridge(in: context, htmlSession: htmlSession, throwJS: throwJS)
        installHTTPBridge(
            in: context,
            state: state,
            effectiveUserAgent: effectiveUserAgent,
            throwJS: throwJS
        )
        installModuleRequireBridge(in: context, throwJS: throwJS)
        installBgmControlBridge(
            in: context,
            state: state,
            effectiveUserAgent: effectiveUserAgent,
            stageContext: stageContext,
            throwJS: throwJS
        )

        // 2. Inject `env` metadata and headless WebView stage/contract definitions
        let envValue: SourceValue = .object([
            "packageName": .string(package.manifest.packageName),
            "sourceName": .string(package.manifest.name),
            "versionName": .string(package.manifest.versionName),
            "versionCode": .int(package.manifest.versionCode),
            "parserVersion": .string(BgmSourceParser.version),
            "userAgent": .string(effectiveUserAgent),
            "manifest": .object(package.manifest.rawRepresentation),
        ])
        let envJSON = try envValue.toJSONString()
        context.setObject(envJSON, forKeyedSubscript: "__bgm_env_json" as NSString)
        context.setObject(
            stageContext?.stage.rawValue ?? (NSNull() as Any),
            forKeyedSubscript: "__bgm_current_stage" as NSString
        )
        let contractsValue: SourceValue = .object([
            SourceHeadlessWebViewStage.search.rawValue: SourceHeadlessWebViewContract.standard(for: .search).toSourceValue(),
            SourceHeadlessWebViewStage.episodes.rawValue: SourceHeadlessWebViewContract.standard(for: .episodes).toSourceValue(),
            SourceHeadlessWebViewStage.video.rawValue: SourceHeadlessWebViewContract.standard(for: .video).toSourceValue(),
        ])
        context.setObject(
            try contractsValue.toJSONString(),
            forKeyedSubscript: "__bgm_headless_contracts_json" as NSString
        )

        // 3. Evaluate standard JS runtime prelude
        context.evaluateScript(Self.bootstrapPreludeJS, withSourceURL: URL(string: "bgm://runtime/prelude.js"))
        if let err = latestJSExceptionMessage {
            throw SourceParserError.scriptExecutionFailed(function: "bootstrap", message: err)
        }

        // 4. Prepare CommonJS `module` / `exports` + `require` for entry script and evaluate entry script
        let entryDir = Self.parentDirectory(of: package.manifest.scriptPath)
        context.setObject(entryDir, forKeyedSubscript: "__bgm_entry_dir" as NSString)
        context.evaluateScript(
            """
            var module = { exports: {} };
            var exports = module.exports;
            var require = __bgm_makeRequire(__bgm_entry_dir);
            """,
            withSourceURL: URL(string: "bgm://runtime/entry-init.js")
        )

        context.evaluateScript(
            entrySource,
            withSourceURL: URL(string: "bgm://module/\(package.manifest.scriptPath)")
        )
        if let headlessRequest = state.headlessWebViewRequest {
            return .headlessWebViewRequested(headlessRequest)
        }
        if state.requestedCookieVerification {
            return .cookieVerificationRequested(reason: state.cookieVerificationReason)
        }
        if let searchFailureMessage = state.searchFailureMessage {
            return .searchFailed(message: searchFailureMessage)
        }
        if let fatal = state.fatalError {
            throw fatal
        }
        if let err = latestJSExceptionMessage {
            throw SourceParserError.scriptExecutionFailed(function: package.manifest.scriptPath, message: err)
        }

        // 5. Invoke target function (resolving either global function or `module.exports.<functionName>`)
        let argJSON = try argument.toJSONString()
        context.setObject(functionName, forKeyedSubscript: "__bgm_target_fn" as NSString)
        context.setObject(argJSON, forKeyedSubscript: "__bgm_arg_json" as NSString)
        context.setObject(!requireFunction, forKeyedSubscript: "__bgm_optional_fn" as NSString)

        let rawOutput = context.evaluateScript(
            """
            (function() {
                const fnName = __bgm_target_fn;
                let fn = (typeof globalThis[fnName] === 'function') ? globalThis[fnName] : null;
                if (!fn && module && module.exports && typeof module.exports[fnName] === 'function') {
                    fn = module.exports[fnName].bind(module.exports);
                }
                if (!fn && exports && typeof exports[fnName] === 'function') {
                    fn = exports[fnName].bind(exports);
                }
                if (typeof fn !== 'function') {
                    if (__bgm_optional_fn) {
                        return "__BGM_OPTIONAL_FUNCTION_MISSING__";
                    }
                    throw new Error("Function '" + fnName + "' is not defined in module script.");
                }
                const arg = JSON.parse(__bgm_arg_json);
                let result = fn(arg);
                if (result && typeof result.then === 'function') {
                    let settled = false;
                    let resolvedValue = null;
                    let rejectedError = null;
                    result.then(
                        function(v) { settled = true; resolvedValue = v; },
                        function(e) { settled = true; rejectedError = e || new Error('Promise rejected'); }
                    );
                    if (rejectedError) {
                        throw rejectedError;
                    }
                    if (!settled) {
                        throw new Error("Async Promise in '" + fnName + "' did not settle synchronously.");
                    }
                    result = resolvedValue;
                }
                if (result === undefined) {
                    return "null";
                }
                return JSON.stringify(result);
            })()
            """,
            withSourceURL: URL(string: "bgm://runtime/invoke.js")
        )

        if let headlessRequest = state.headlessWebViewRequest {
            BgmSourceParser.logger.i(
                "[\(package.manifest.packageName)] JS '\(functionName)' handed off execution to headless WebView (stage=\(headlessRequest.stage.rawValue))"
            )
            return .headlessWebViewRequested(headlessRequest)
        }
        if state.requestedCookieVerification {
            BgmSourceParser.logger.w(
                "[\(package.manifest.packageName)] JS '\(functionName)' requested cookie verification: \(state.cookieVerificationReason ?? "no reason")"
            )
            return .cookieVerificationRequested(reason: state.cookieVerificationReason)
        }
        if let searchFailureMessage = state.searchFailureMessage {
            BgmSourceParser.logger.w(
                "[\(package.manifest.packageName)] JS '\(functionName)' reported custom search failure: \(searchFailureMessage)"
            )
            return .searchFailed(message: searchFailureMessage)
        }
        if let fatal = state.fatalError {
            throw fatal
        }
        if let err = latestJSExceptionMessage {
            throw SourceParserError.scriptExecutionFailed(function: functionName, message: err)
        }

        guard let jsonText = rawOutput?.toString() else {
            return .value(.null)
        }
        if !requireFunction && jsonText == "__BGM_OPTIONAL_FUNCTION_MISSING__" {
            return nil
        }
        do {
            let decoded = try SourceValue.fromJSONString(jsonText)
            return .value(decoded)
        } catch {
            throw SourceParserError.invalidScriptOutput(
                function: functionName,
                message: "Unable to serialize return value as JSON: \(error.localizedDescription)"
            )
        }
    }

    // MARK: - Native Bridges

    private func installConsoleBridge(in context: JSContext, state: InvocationState, functionName: String) {
        let logHandler = configuration.onConsoleLog
        let packageName = package.manifest.packageName
        let logBlock: @convention(block) (String, String) -> Void = { level, message in
            guard !state.isTerminatedByControlSignal else { return }
            let normalized = level.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let formatted = "[\(packageName)][JS][\(functionName)] \(message)"
            switch normalized {
            case "error":
                BgmSourceParser.logger.e(formatted)
            case "warn", "warning":
                BgmSourceParser.logger.w(formatted)
            case "info":
                BgmSourceParser.logger.i(formatted)
            default:
                BgmSourceParser.logger.v(formatted)
            }
            logHandler?(level, message)
        }
        context.setObject(logBlock, forKeyedSubscript: "__native_console_log" as NSString)
    }

    private func installBgmControlBridge(
        in context: JSContext,
        state: InvocationState,
        effectiveUserAgent: String,
        stageContext: SourceJSStageContext?,
        throwJS: @escaping (JSContext, String) -> Void
    ) {
        let storeRef = store
        let packageRef = package
        let defaultHeadlessTimeout = configuration.defaultHeadlessWebViewTimeout
        let customAuthorizer = configuration.headlessWebViewAuthorizer

        let requireCookieBlock: @convention(block) (String) -> Void = { reason in
            if state.isTerminatedByControlSignal {
                if let current = JSContext.current() {
                    throwJS(current, state.controlSignalToken)
                }
                return
            }
            state.requestedCookieVerification = true
            let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            state.cookieVerificationReason = trimmed.isEmpty ? nil : trimmed
            if let current = JSContext.current() {
                throwJS(current, "__BGM_COOKIE_VERIFICATION_REQUIRED__")
            }
        }
        context.setObject(requireCookieBlock, forKeyedSubscript: "__native_require_cookie_verification" as NSString)

        // Allow scripts to clear cookies & request verification in one step if needed.
        let invalidateCookiesBlock: @convention(block) () -> Void = {
            guard !state.isTerminatedByControlSignal else { return }
            try? storeRef.clearCookies()
        }
        context.setObject(invalidateCookiesBlock, forKeyedSubscript: "__native_clear_cookies_silent" as NSString)

        // Allow scripts to report a user-facing search failure message without exposing raw JS stack traces.
        let failSearchBlock: @convention(block) (String) -> Void = { message in
            if state.isTerminatedByControlSignal {
                if let current = JSContext.current() {
                    throwJS(current, state.controlSignalToken)
                }
                return
            }
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            state.searchFailureMessage = trimmed.isEmpty ? "搜索失败，请重试。" : trimmed
            if let current = JSContext.current() {
                throwJS(current, "__BGM_SEARCH_FAILED__")
            }
        }
        context.setObject(failSearchBlock, forKeyedSubscript: "__native_fail_search" as NSString)

        // Headless WebView invocation bridge with explicit validation, first-time user authorization,
        // stop-on-approve handoff, and continue-on-deny notification back to the calling JS.
        let requestHeadlessBlock: @convention(block) (String) -> String = { optionsJSON in
            if state.isTerminatedByControlSignal {
                if let current = JSContext.current() {
                    throwJS(current, state.controlSignalToken)
                }
                return #"{"approved":false,"status":"terminated"}"#
            }

            func failWith(_ error: SourceParserError) -> String {
                state.fatalError = error
                if let current = JSContext.current() {
                    throwJS(current, error.localizedDescription)
                }
                return #"{"approved":false,"status":"error"}"#
            }

            guard let stageContext else {
                return failWith(
                    .invalidRequestConfiguration(
                        "Headless WebView is only available in native 'search', 'episodes', and 'video' stages."
                    )
                )
            }

            let parsed: SourceValue
            do {
                parsed = try SourceValue.fromJSONString(optionsJSON)
            } catch {
                return failWith(
                    .invalidRequestConfiguration("bgm.requestHeadlessWebView options must be valid JSON: \(error.localizedDescription)")
                )
            }
            guard let obj = parsed.objectValue else {
                return failWith(
                    .invalidRequestConfiguration("bgm.requestHeadlessWebView expects an options object.")
                )
            }

            // 1. Validate triggering stage (required)
            guard let rawStage = obj["stage"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let requestedStage = SourceHeadlessWebViewStage(rawValue: rawStage) else {
                return failWith(
                    .invalidRequestConfiguration("bgm.requestHeadlessWebView requires 'stage' ('search', 'episodes', or 'video').")
                )
            }
            guard requestedStage == stageContext.stage else {
                return failWith(
                    .invalidRequestConfiguration(
                        "Headless WebView stage mismatch: requested '\(requestedStage.rawValue)' inside '\(stageContext.stage.rawValue)' stage."
                    )
                )
            }

            // 2. Validate script content (inline `script` OR archive `scriptPath`, required)
            let inlineScript = obj["script"]?.stringValue
            let hasInlineScript = (inlineScript?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            let rawScriptPath = obj["scriptPath"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasScriptPath = (rawScriptPath?.isEmpty == false)
            if hasInlineScript == hasScriptPath {
                return failWith(
                    .invalidRequestConfiguration(
                        "bgm.requestHeadlessWebView requires exactly one of 'script' (inline JS) or 'scriptPath' (packaged .js file path)."
                    )
                )
            }

            let scriptSource: String
            let scriptLabel: String
            if let inlineScript, hasInlineScript {
                scriptSource = inlineScript
                scriptLabel = "inline-\(requestedStage.rawValue).js"
            } else if let rawScriptPath {
                let entryDir = Self.parentDirectory(of: packageRef.manifest.scriptPath)
                let candidates = rawScriptPath.lowercased().hasSuffix(".js")
                    ? [rawScriptPath]
                    : [rawScriptPath, rawScriptPath + ".js"]
                var loaded: (path: String, source: String)?
                let searchBaseDirs = entryDir.isEmpty ? [""] : [entryDir, ""]
                outer: for baseDir in searchBaseDirs {
                    for candidate in candidates {
                        guard let normalized = try? SourceZipArchive.resolveRelativePath(candidate, baseDirectory: baseDir) else {
                            continue
                        }
                        if let text = try? packageRef.archive.utf8String(forRelativePath: normalized) {
                            loaded = (normalized, text)
                            break outer
                        }
                    }
                }
                guard let loaded else {
                    return failWith(.missingScriptFile(rawScriptPath))
                }
                scriptSource = loaded.source
                scriptLabel = loaded.path
            } else {
                return failWith(
                    .invalidRequestConfiguration("bgm.requestHeadlessWebView requires valid script content.")
                )
            }

            // 3. Validate explicit parser-to-WebView callback contract if supplied
            let expectedContract = SourceHeadlessWebViewContract.standard(for: requestedStage)
            if let contractVal = obj["contract"], !contractVal.isNull {
                guard let contractObj = contractVal.objectValue else {
                    return failWith(
                        .invalidRequestConfiguration("bgm.requestHeadlessWebView 'contract' must be an object.")
                    )
                }
                if let cStage = contractObj["stage"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !cStage.isEmpty, cStage != requestedStage.rawValue {
                    return failWith(
                        .invalidRequestConfiguration(
                            "Headless WebView contract stage mismatch: contract declares '\(cStage)', expected '\(requestedStage.rawValue)'."
                        )
                    )
                }
                if let cType = contractObj["resultType"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !cType.isEmpty, cType != expectedContract.resultType {
                    return failWith(
                        .invalidRequestConfiguration(
                            "Headless WebView contract resultType mismatch: contract declares '\(cType)', expected '\(expectedContract.resultType)'."
                        )
                    )
                }
            }

            // 4. Resolve target URL/request (defaults to current stage request)
            let defaultAction = stageContext.defaultAction
            let targetURL: URL
            let method: SourceHTTPMethod
            let bodyData: Data?
            var mergedHeaders = defaultAction.headers

            if let rawURL = obj["url"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawURL.isEmpty {
                guard let resolved = SourceURLResolver.resolve(rawURL, baseURL: defaultAction.url),
                      let scheme = resolved.scheme?.lowercased(),
                      scheme == "http" || scheme == "https" else {
                    return failWith(
                        .invalidRequestConfiguration("Invalid http(s) URL in bgm.requestHeadlessWebView: '\(rawURL)'.")
                    )
                }
                targetURL = resolved
                if let rawMethod = obj["method"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !rawMethod.isEmpty {
                    guard let parsedMethod = SourceHTTPMethod(rawValue: rawMethod.uppercased()) else {
                        return failWith(
                            .invalidRequestConfiguration("Unsupported HTTP method '\(rawMethod)' in bgm.requestHeadlessWebView.")
                        )
                    }
                    method = parsedMethod
                } else {
                    method = .get
                }
                bodyData = obj["body"]?.stringValue.map { Data($0.utf8) }
            } else {
                targetURL = defaultAction.url
                if let rawMethod = obj["method"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !rawMethod.isEmpty {
                    guard let parsedMethod = SourceHTTPMethod(rawValue: rawMethod.uppercased()) else {
                        return failWith(
                            .invalidRequestConfiguration("Unsupported HTTP method '\(rawMethod)' in bgm.requestHeadlessWebView.")
                        )
                    }
                    method = parsedMethod
                } else {
                    method = defaultAction.method
                }
                if let rawBody = obj["body"]?.stringValue {
                    bodyData = Data(rawBody.utf8)
                } else {
                    bodyData = defaultAction.body
                }
            }

            if let headerObj = obj["headers"]?.objectValue {
                for (k, v) in headerObj {
                    if let text = v.coercedStringValue {
                        mergedHeaders[k] = text
                    }
                }
            }

            let resolvedUA: String
            if let overrideUA = obj["userAgent"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
               !overrideUA.isEmpty {
                resolvedUA = overrideUA
                mergedHeaders["User-Agent"] = overrideUA
            } else if let existingUA = mergedHeaders.first(where: { $0.key.caseInsensitiveCompare("User-Agent") == .orderedSame })?.value {
                resolvedUA = existingUA
            } else {
                resolvedUA = effectiveUserAgent
                mergedHeaders["User-Agent"] = effectiveUserAgent
            }

            let htmlString = obj["html"]?.stringValue
            let injectionTime: SourceWebViewScriptInjectionTime
            if let rawTime = obj["injectionTime"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawTime.isEmpty {
                guard let parsedTime = SourceWebViewScriptInjectionTime(rawValue: rawTime) else {
                    return failWith(
                        .invalidRequestConfiguration("Invalid 'injectionTime' in bgm.requestHeadlessWebView: expected 'documentStart' or 'documentEnd'.")
                    )
                }
                injectionTime = parsedTime
            } else {
                injectionTime = .documentEnd
            }
            let forMainFrameOnly = obj["forMainFrameOnly"]?.boolValue ?? false
            let rawTimeout = obj["timeout"]?.doubleValue ?? defaultHeadlessTimeout
            let clampedTimeout = min(max(rawTimeout, 1.0), 120.0)
            let arguments = obj["args"] ?? .null

            // 5. Check persisted per-module authorization; prompt user once if not yet determined.
            let approved: Bool
            let authStatus: String
            switch storeRef.headlessWebViewAuthorization() {
            case .allowed:
                approved = true
                authStatus = "allowed"
            case .denied:
                approved = false
                authStatus = "denied"
            case .notDetermined:
                let prompt = SourceHeadlessWebViewAuthorizationPrompt(
                    packageName: packageRef.manifest.packageName,
                    sourceName: packageRef.manifest.name,
                    stage: requestedStage,
                    targetURL: targetURL
                )
                let semaphore = DispatchSemaphore(value: 0)
                var outcome: (approved: Bool, status: String) = (false, "unavailable")
                Task {
                    outcome = await SourceHeadlessWebViewAuthorizationCoordinator.shared.requestAuthorization(
                        prompt: prompt,
                        store: storeRef,
                        customHandler: customAuthorizer
                    )
                    semaphore.signal()
                }
                semaphore.wait()
                approved = outcome.approved
                authStatus = outcome.status
            }

            guard approved else {
                BgmSourceParser.logger.i(
                    "[\(packageRef.manifest.packageName)] Headless WebView request not approved (stage=\(requestedStage.rawValue), status=\(authStatus)); notifying original JS to continue."
                )
                return (try? SourceValue.object([
                    "approved": .bool(false),
                    "status": .string(authStatus),
                    "stage": .string(requestedStage.rawValue),
                ]).toJSONString()) ?? #"{"approved":false,"status":"denied"}"#
            }

            // 6. Approved: record handoff request and immediately terminate original JS execution.
            state.headlessWebViewRequest = SourceHeadlessWebViewRequest(
                packageName: packageRef.manifest.packageName,
                sourceName: packageRef.manifest.name,
                stage: requestedStage,
                url: targetURL,
                method: method,
                headers: mergedHeaders,
                body: bodyData,
                htmlString: htmlString,
                userAgent: resolvedUA,
                scriptSource: scriptSource,
                scriptLabel: scriptLabel,
                injectionTime: injectionTime,
                forMainFrameOnly: forMainFrameOnly,
                timeoutInterval: clampedTimeout,
                arguments: arguments,
                contract: expectedContract
            )
            if let current = JSContext.current() {
                throwJS(current, "__BGM_HEADLESS_WEBVIEW_HANDOFF__")
            }
            return #"{"approved":true,"status":"allowed"}"#
        }
        context.setObject(requestHeadlessBlock, forKeyedSubscript: "__native_request_headless_webview" as NSString)
    }

    private func installStorageBridge(
        in context: JSContext,
        state: InvocationState,
        throwJS: @escaping (JSContext, String) -> Void
    ) {
        let storeRef = store

        let getBlock: @convention(block) (String) -> String? = { key in
            guard let val = storeRef.value(forKey: key) else { return nil }
            return try? val.toJSONString()
        }

        let setBlock: @convention(block) (String, String) -> Void = { key, jsonValue in
            if state.isTerminatedByControlSignal {
                if let ctx = JSContext.current() { throwJS(ctx, state.controlSignalToken) }
                return
            }
            do {
                let parsed = try SourceValue.fromJSONString(jsonValue)
                try storeRef.setValue(parsed, forKey: key)
            } catch let err as SourceParserError {
                state.fatalError = err
                if let ctx = JSContext.current() { throwJS(ctx, err.localizedDescription) }
            } catch {
                let err = SourceParserError.storageFailure(error.localizedDescription)
                state.fatalError = err
                if let ctx = JSContext.current() { throwJS(ctx, err.localizedDescription) }
            }
        }

        let removeBlock: @convention(block) (String) -> Void = { key in
            if state.isTerminatedByControlSignal {
                if let ctx = JSContext.current() { throwJS(ctx, state.controlSignalToken) }
                return
            }
            do {
                try storeRef.removeValue(forKey: key)
            } catch {
                let err = SourceParserError.storageFailure(error.localizedDescription)
                state.fatalError = err
                if let ctx = JSContext.current() { throwJS(ctx, err.localizedDescription) }
            }
        }

        let hasBlock: @convention(block) (String) -> Bool = { key in
            storeRef.hasValue(forKey: key)
        }

        let keysBlock: @convention(block) () -> [String] = {
            storeRef.keys()
        }

        let getAllBlock: @convention(block) () -> String = {
            let all = SourceValue.object(storeRef.allValues())
            return (try? all.toJSONString()) ?? "{}"
        }

        let clearBlock: @convention(block) () -> Void = {
            if state.isTerminatedByControlSignal {
                if let ctx = JSContext.current() { throwJS(ctx, state.controlSignalToken) }
                return
            }
            do {
                try storeRef.clearValues()
            } catch {
                let err = SourceParserError.storageFailure(error.localizedDescription)
                state.fatalError = err
                if let ctx = JSContext.current() { throwJS(ctx, err.localizedDescription) }
            }
        }

        context.setObject(getBlock, forKeyedSubscript: "__native_storage_get" as NSString)
        context.setObject(setBlock, forKeyedSubscript: "__native_storage_set" as NSString)
        context.setObject(removeBlock, forKeyedSubscript: "__native_storage_remove" as NSString)
        context.setObject(hasBlock, forKeyedSubscript: "__native_storage_has" as NSString)
        context.setObject(keysBlock, forKeyedSubscript: "__native_storage_keys" as NSString)
        context.setObject(getAllBlock, forKeyedSubscript: "__native_storage_get_all" as NSString)
        context.setObject(clearBlock, forKeyedSubscript: "__native_storage_clear" as NSString)
    }

    private func installCookieBridge(
        in context: JSContext,
        state: InvocationState,
        throwJS: @escaping (JSContext, String) -> Void
    ) {
        let storeRef = store

        let getAllBlock: @convention(block) (String) -> [String: String] = { urlText in
            let url = urlText.isEmpty ? nil : SourceURLResolver.resolve(urlText, baseURL: nil)
            return storeRef.cookieDictionary(matching: url)
        }

        let getHeaderBlock: @convention(block) (String) -> String = { urlText in
            let url = urlText.isEmpty ? nil : SourceURLResolver.resolve(urlText, baseURL: nil)
            return storeRef.cookieHeader(for: url) ?? ""
        }

        let setBlock: @convention(block) (String, String, String, String, Bool) -> Void = { name, value, domain, path, secure in
            if state.isTerminatedByControlSignal {
                if let ctx = JSContext.current() { throwJS(ctx, state.controlSignalToken) }
                return
            }
            do {
                let cookie = SourceStoredCookie(
                    name: name,
                    value: value,
                    domain: domain,
                    path: path.isEmpty ? "/" : path,
                    expiresAt: nil,
                    isSecure: secure,
                    isHTTPOnly: false
                )
                try storeRef.upsertCookie(cookie)
            } catch {
                let err = SourceParserError.storageFailure(error.localizedDescription)
                state.fatalError = err
                if let ctx = JSContext.current() { throwJS(ctx, err.localizedDescription) }
            }
        }

        let removeBlock: @convention(block) (String, String) -> Void = { name, domain in
            if state.isTerminatedByControlSignal {
                if let ctx = JSContext.current() { throwJS(ctx, state.controlSignalToken) }
                return
            }
            try? storeRef.removeCookie(named: name, domain: domain.isEmpty ? nil : domain)
        }

        let clearBlock: @convention(block) () -> Void = {
            if state.isTerminatedByControlSignal {
                if let ctx = JSContext.current() { throwJS(ctx, state.controlSignalToken) }
                return
            }
            try? storeRef.clearCookies()
        }

        context.setObject(getAllBlock, forKeyedSubscript: "__native_cookies_get_all" as NSString)
        context.setObject(getHeaderBlock, forKeyedSubscript: "__native_cookies_get_header" as NSString)
        context.setObject(setBlock, forKeyedSubscript: "__native_cookies_set" as NSString)
        context.setObject(removeBlock, forKeyedSubscript: "__native_cookies_remove" as NSString)
        context.setObject(clearBlock, forKeyedSubscript: "__native_cookies_clear" as NSString)
    }

    private func installCodecAndURLBridge(in context: JSContext) {
        let b64Encode: @convention(block) (String) -> String = { text in
            Data(text.utf8).base64EncodedString()
        }
        let b64Decode: @convention(block) (String) -> String = { encoded in
            var padded = encoded
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            let rem = padded.count % 4
            if rem > 0 { padded += String(repeating: "=", count: 4 - rem) }
            guard let data = Data(base64Encoded: padded) else { return "" }
            return String(decoding: data, as: UTF8.self)
        }
        let hexEncode: @convention(block) (String) -> String = { text in
            Data(text.utf8).map { String(format: "%02x", $0) }.joined()
        }
        let hexDecode: @convention(block) (String) -> String = { hex in
            let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            guard cleaned.count.isMultiple(of: 2) else { return "" }
            var bytes = Data(capacity: cleaned.count / 2)
            var idx = cleaned.startIndex
            while idx < cleaned.endIndex {
                let next = cleaned.index(idx, offsetBy: 2)
                guard let byte = UInt8(cleaned[idx..<next], radix: 16) else { return "" }
                bytes.append(byte)
                idx = next
            }
            return String(decoding: bytes, as: UTF8.self)
        }
        let urlEncode: @convention(block) (String) -> String = { text in
            SourceRequestTemplate.formURLEncode(text)
        }
        let urlDecode: @convention(block) (String) -> String = { text in
            let plusReplaced = text.replacingOccurrences(of: "+", with: " ")
            return plusReplaced.removingPercentEncoding ?? text
        }
        let md5Block: @convention(block) (String) -> String = { text in
            let digest = Insecure.MD5.hash(data: Data(text.utf8))
            return digest.map { String(format: "%02x", $0) }.joined()
        }
        let sha1Block: @convention(block) (String) -> String = { text in
            let digest = Insecure.SHA1.hash(data: Data(text.utf8))
            return digest.map { String(format: "%02x", $0) }.joined()
        }
        let sha256Block: @convention(block) (String) -> String = { text in
            let digest = SHA256.hash(data: Data(text.utf8))
            return digest.map { String(format: "%02x", $0) }.joined()
        }
        let hmacSha256Block: @convention(block) (String, String) -> String = { message, secret in
            let key = SymmetricKey(data: Data(secret.utf8))
            let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: key)
            return Data(mac).map { String(format: "%02x", $0) }.joined()
        }
        let urlResolveBlock: @convention(block) (String, String) -> String = { relative, base in
            let baseURL = base.isEmpty ? nil : SourceURLResolver.resolve(base, baseURL: nil)
            return SourceURLResolver.resolve(relative, baseURL: baseURL)?.absoluteString ?? relative
        }

        context.setObject(b64Encode, forKeyedSubscript: "__native_b64_encode" as NSString)
        context.setObject(b64Decode, forKeyedSubscript: "__native_b64_decode" as NSString)
        context.setObject(hexEncode, forKeyedSubscript: "__native_hex_encode" as NSString)
        context.setObject(hexDecode, forKeyedSubscript: "__native_hex_decode" as NSString)
        context.setObject(urlEncode, forKeyedSubscript: "__native_url_encode" as NSString)
        context.setObject(urlDecode, forKeyedSubscript: "__native_url_decode" as NSString)
        context.setObject(md5Block, forKeyedSubscript: "__native_md5" as NSString)
        context.setObject(sha1Block, forKeyedSubscript: "__native_sha1" as NSString)
        context.setObject(sha256Block, forKeyedSubscript: "__native_sha256" as NSString)
        context.setObject(hmacSha256Block, forKeyedSubscript: "__native_hmac_sha256" as NSString)
        context.setObject(urlResolveBlock, forKeyedSubscript: "__native_url_resolve" as NSString)
    }

    private func installHTMLBridge(
        in context: JSContext,
        htmlSession: SourceHTMLBridgeSession,
        throwJS: @escaping (JSContext, String) -> Void
    ) {
        let parseBlock: @convention(block) (String, String, Bool) -> Int = { html, baseURI, asFragment in
            do {
                return try htmlSession.parseDocument(html: html, baseURI: baseURI, asFragment: asFragment)
            } catch {
                if let ctx = JSContext.current() { throwJS(ctx, "HTML parse error: \(error.localizedDescription)") }
                return 0
            }
        }
        let selectBlock: @convention(block) (Int, String) -> [Int] = { handle, selector in
            do {
                return try htmlSession.select(handle: handle, cssQuery: selector)
            } catch {
                if let ctx = JSContext.current() { throwJS(ctx, "Invalid CSS selector '\(selector)': \(error.localizedDescription)") }
                return []
            }
        }
        let selectFirstBlock: @convention(block) (Int, String) -> Int = { handle, selector in
            do {
                return try htmlSession.selectFirst(handle: handle, cssQuery: selector) ?? 0
            } catch {
                if let ctx = JSContext.current() { throwJS(ctx, "Invalid CSS selector '\(selector)': \(error.localizedDescription)") }
                return 0
            }
        }
        let textBlock: @convention(block) (Int, Bool) -> String = { handle, ownOnly in
            (try? htmlSession.text(handle: handle, ownOnly: ownOnly)) ?? ""
        }
        let innerHTMLBlock: @convention(block) (Int) -> String = { handle in
            (try? htmlSession.innerHTML(handle: handle)) ?? ""
        }
        let outerHTMLBlock: @convention(block) (Int) -> String = { handle in
            (try? htmlSession.outerHTML(handle: handle)) ?? ""
        }
        let dataBlock: @convention(block) (Int) -> String = { handle in
            (try? htmlSession.data(handle: handle)) ?? ""
        }
        let attrBlock: @convention(block) (Int, String) -> String = { handle, key in
            (try? htmlSession.attribute(handle: handle, key: key)) ?? ""
        }
        let hasAttrBlock: @convention(block) (Int, String) -> Bool = { handle, key in
            (try? htmlSession.hasAttribute(handle: handle, key: key)) ?? false
        }
        let absUrlBlock: @convention(block) (Int, String) -> String = { handle, key in
            (try? htmlSession.absoluteURL(handle: handle, attributeKey: key)) ?? ""
        }
        let tagNameBlock: @convention(block) (Int) -> String = { handle in
            (try? htmlSession.tagName(handle: handle)) ?? ""
        }
        let idBlock: @convention(block) (Int) -> String = { handle in
            (try? htmlSession.id(handle: handle)) ?? ""
        }
        let hasClassBlock: @convention(block) (Int, String) -> Bool = { handle, name in
            (try? htmlSession.hasClass(handle: handle, className: name)) ?? false
        }
        let parentBlock: @convention(block) (Int) -> Int = { handle in
            (try? htmlSession.parent(handle: handle)) ?? 0
        }
        let childrenBlock: @convention(block) (Int) -> [Int] = { handle in
            (try? htmlSession.children(handle: handle)) ?? []
        }
        let nextSiblingBlock: @convention(block) (Int) -> Int = { handle in
            (try? htmlSession.nextSibling(handle: handle)) ?? 0
        }
        let prevSiblingBlock: @convention(block) (Int) -> Int = { handle in
            (try? htmlSession.previousSibling(handle: handle)) ?? 0
        }

        context.setObject(parseBlock, forKeyedSubscript: "__native_html_parse" as NSString)
        context.setObject(selectBlock, forKeyedSubscript: "__native_html_select" as NSString)
        context.setObject(selectFirstBlock, forKeyedSubscript: "__native_html_select_first" as NSString)
        context.setObject(textBlock, forKeyedSubscript: "__native_html_text" as NSString)
        context.setObject(innerHTMLBlock, forKeyedSubscript: "__native_html_inner" as NSString)
        context.setObject(outerHTMLBlock, forKeyedSubscript: "__native_html_outer" as NSString)
        context.setObject(dataBlock, forKeyedSubscript: "__native_html_data" as NSString)
        context.setObject(attrBlock, forKeyedSubscript: "__native_html_attr" as NSString)
        context.setObject(hasAttrBlock, forKeyedSubscript: "__native_html_has_attr" as NSString)
        context.setObject(absUrlBlock, forKeyedSubscript: "__native_html_abs_url" as NSString)
        context.setObject(tagNameBlock, forKeyedSubscript: "__native_html_tag" as NSString)
        context.setObject(idBlock, forKeyedSubscript: "__native_html_id" as NSString)
        context.setObject(hasClassBlock, forKeyedSubscript: "__native_html_has_class" as NSString)
        context.setObject(parentBlock, forKeyedSubscript: "__native_html_parent" as NSString)
        context.setObject(childrenBlock, forKeyedSubscript: "__native_html_children" as NSString)
        context.setObject(nextSiblingBlock, forKeyedSubscript: "__native_html_next_sibling" as NSString)
        context.setObject(prevSiblingBlock, forKeyedSubscript: "__native_html_prev_sibling" as NSString)
    }

    private func installHTTPBridge(
        in context: JSContext,
        state: InvocationState,
        effectiveUserAgent: String,
        throwJS: @escaping (JSContext, String) -> Void
    ) {
        let transport = httpTransport
        let storeRef = store
        let maxRequests = configuration.maxHTTPRequestsPerExecution
        let defaultTimeout = configuration.defaultRequestTimeout

        let requestBlock: @convention(block) (String) -> String = { optionsJSON in
            if state.isTerminatedByControlSignal {
                if let ctx = JSContext.current() { throwJS(ctx, state.controlSignalToken) }
                return "{}"
            }
            if state.httpRequestCount >= maxRequests {
                let err = SourceParserError.httpRequestLimitExceeded(maxRequests)
                state.fatalError = err
                if let ctx = JSContext.current() { throwJS(ctx, err.localizedDescription) }
                return "{}"
            }
            state.httpRequestCount += 1

            do {
                let parsed = try SourceValue.fromJSONString(optionsJSON)
                guard let obj = parsed.objectValue,
                      let rawURL = obj["url"]?.stringValue,
                      !rawURL.isEmpty else {
                    throw SourceParserError.invalidRequestConfiguration("http.request requires a non-empty 'url' string.")
                }

                // Append optional query `params`
                var resolvedURLString = rawURL
                if let paramsObj = obj["params"]?.objectValue, !paramsObj.isEmpty {
                    if var components = URLComponents(string: resolvedURLString) {
                        var items = components.queryItems ?? []
                        for key in paramsObj.keys.sorted() {
                            if let val = paramsObj[key]?.coercedStringValue {
                                items.append(URLQueryItem(name: key, value: val))
                            }
                        }
                        components.queryItems = items
                        if let built = components.url?.absoluteString {
                            resolvedURLString = built
                        }
                    }
                }

                guard let targetURL = SourceURLResolver.resolve(resolvedURLString, baseURL: nil) else {
                    throw SourceParserError.invalidRequestConfiguration("Invalid URL in http.request: '\(rawURL)'.")
                }

                let method = (obj["method"]?.stringValue ?? "GET").uppercased()
                var headers: [String: String] = [:]
                if let headerObj = obj["headers"]?.objectValue {
                    for (k, v) in headerObj {
                        if let text = v.coercedStringValue {
                            headers[k] = text
                        }
                    }
                }

                if !headers.keys.contains(where: { $0.caseInsensitiveCompare("User-Agent") == .orderedSame }) {
                    headers["User-Agent"] = effectiveUserAgent
                }

                let includeCookies = obj["includeCookies"]?.boolValue ?? true
                if includeCookies,
                   !headers.keys.contains(where: { $0.caseInsensitiveCompare("Cookie") == .orderedSame }),
                   let cookieHeader = storeRef.cookieHeader(for: targetURL) {
                    headers["Cookie"] = cookieHeader
                }

                var bodyData: Data?
                if let bodyString = obj["body"]?.stringValue {
                    bodyData = Data(bodyString.utf8)
                } else if let bodyBase64 = obj["bodyBase64"]?.stringValue,
                          let decoded = Data(base64Encoded: bodyBase64) {
                    bodyData = decoded
                }

                let encoding = obj["encoding"]?.stringValue
                let timeout = obj["timeout"]?.doubleValue ?? defaultTimeout
                let followRedirects = obj["followRedirects"]?.boolValue ?? true

                let spec = SourceHTTPRequestSpec(
                    url: targetURL,
                    method: method,
                    headers: headers,
                    body: bodyData,
                    preferredEncoding: encoding,
                    timeoutInterval: max(1.0, timeout),
                    followRedirects: followRedirects
                )
                let response = try transport.send(spec)

                let saveCookies = obj["saveCookies"]?.boolValue ?? true
                if saveCookies {
                    let receivedCookies = HTTPCookie.cookies(
                        withResponseHeaderFields: response.headers,
                        for: response.finalURL
                    )
                    if !receivedCookies.isEmpty {
                        try? storeRef.saveHTTPCookies(receivedCookies)
                    }
                }

                var headerValues: [String: SourceValue] = [:]
                for (k, v) in response.headers {
                    headerValues[k] = .string(v)
                }

                let responsePayload: SourceValue = .object([
                    "status": .int(response.statusCode),
                    "ok": .bool((200..<300).contains(response.statusCode)),
                    "url": .string(response.finalURL.absoluteString),
                    "headers": .object(headerValues),
                    "body": .string(response.decodedBody),
                    "bodyBase64": .string(response.rawBody.base64EncodedString()),
                ])
                return try responsePayload.toJSONString()
            } catch let err as SourceParserError {
                if let ctx = JSContext.current() { throwJS(ctx, err.localizedDescription) }
                return "{}"
            } catch {
                if let ctx = JSContext.current() { throwJS(ctx, error.localizedDescription) }
                return "{}"
            }
        }

        context.setObject(requestBlock, forKeyedSubscript: "__native_http_request" as NSString)
    }

    private func installModuleRequireBridge(
        in context: JSContext,
        throwJS: @escaping (JSContext, String) -> Void
    ) {
        let archive = package.archive
        let resolveAndReadModule: @convention(block) (String, String) -> [String: String]? = { requestedPath, baseDir in
            let candidates = requestedPath.lowercased().hasSuffix(".js")
                ? [requestedPath]
                : [requestedPath, requestedPath + ".js"]
            for candidate in candidates {
                do {
                    let normalized = try SourceZipArchive.resolveRelativePath(candidate, baseDirectory: baseDir)
                    if let source = try archive.utf8String(forRelativePath: normalized) {
                        return [
                            "path": normalized,
                            "dir": Self.parentDirectory(of: normalized),
                            "source": source,
                        ]
                    }
                } catch {
                    if let ctx = JSContext.current() { throwJS(ctx, error.localizedDescription) }
                    return nil
                }
            }
            if let ctx = JSContext.current() {
                throwJS(ctx, "Cannot find required script module '\(requestedPath)' from '\(baseDir)'.")
            }
            return nil
        }

        context.setObject(resolveAndReadModule, forKeyedSubscript: "__native_read_module" as NSString)
    }

    private static func parentDirectory(of path: String) -> String {
        let parts = path.split(separator: "/")
        guard parts.count > 1 else { return "" }
        return parts.dropLast().joined(separator: "/")
    }

    // MARK: - JavaScript Standard Runtime Prelude

    private static let bootstrapPreludeJS = #"""
    (function() {
        const globalObj = (typeof globalThis !== 'undefined') ? globalThis : this;
        globalObj.globalThis = globalObj;

        // Environment metadata
        globalObj.env = Object.freeze(JSON.parse(__bgm_env_json));

        // Console
        function formatError(error) {
            const message = String(error);
            const stack = error.stack;
            return stack ? message + '\n' + String(stack) : message;
        }
        function formatValue(item) {
            try {
                if (typeof item === 'string') return item;
                if (item instanceof Error) return formatError(item);
                const ancestors = [];
                const json = JSON.stringify(item, function(key, value) {
                    if (typeof value === 'bigint') return String(value) + 'n';
                    if (value instanceof Error) return formatError(value);
                    if (value === null || typeof value !== 'object') return value;
                    while (ancestors.length && ancestors[ancestors.length - 1] !== this) {
                        ancestors.pop();
                    }
                    if (ancestors.indexOf(value) >= 0) return '[Circular]';
                    ancestors.push(value);
                    return value;
                });
                return json === undefined ? String(item) : json;
            } catch (_) {
                try { return String(item); } catch (_) { return '[Unprintable]'; }
            }
        }
        function formatArgs(args) {
            return Array.prototype.slice.call(args).map(formatValue).join(' ');
        }
        globalObj.console = {
            log: function() { __native_console_log('log', formatArgs(arguments)); },
            debug: function() { __native_console_log('debug', formatArgs(arguments)); },
            info: function() { __native_console_log('info', formatArgs(arguments)); },
            warn: function() { __native_console_log('warn', formatArgs(arguments)); },
            error: function() { __native_console_log('error', formatArgs(arguments)); }
        };

        // Codec & standard atob/btoa
        globalObj.codec = Object.freeze({
            base64Encode: function(str) { return __native_b64_encode(String(str ?? '')); },
            base64Decode: function(b64) { return __native_b64_decode(String(b64 ?? '')); },
            hexEncode: function(str) { return __native_hex_encode(String(str ?? '')); },
            hexDecode: function(hex) { return __native_hex_decode(String(hex ?? '')); },
            urlEncode: function(str) { return __native_url_encode(String(str ?? '')); },
            urlDecode: function(str) { return __native_url_decode(String(str ?? '')); },
            md5: function(str) { return __native_md5(String(str ?? '')); },
            sha1: function(str) { return __native_sha1(String(str ?? '')); },
            sha256: function(str) { return __native_sha256(String(str ?? '')); },
            hmacSha256: function(msg, secret) { return __native_hmac_sha256(String(msg ?? ''), String(secret ?? '')); }
        });
        globalObj.btoa = globalObj.codec.base64Encode;
        globalObj.atob = globalObj.codec.base64Decode;

        // URL helpers
        globalObj.url = Object.freeze({
            resolve: function(relative, base) {
                return __native_url_resolve(String(relative ?? ''), String(base ?? ''));
            },
            parseQuery: function(input) {
                const str = String(input ?? '');
                const qIndex = str.indexOf('?');
                const raw = qIndex >= 0 ? str.slice(qIndex + 1).split('#')[0] : str.replace(/^\?/, '');
                const out = {};
                if (!raw) return out;
                raw.split('&').forEach(function(pair) {
                    if (!pair) return;
                    const eq = pair.indexOf('=');
                    const k = eq >= 0 ? pair.slice(0, eq) : pair;
                    const v = eq >= 0 ? pair.slice(eq + 1) : '';
                    out[__native_url_decode(k)] = __native_url_decode(v);
                });
                return out;
            },
            buildQuery: function(params) {
                if (!params || typeof params !== 'object') return '';
                return Object.keys(params)
                    .filter(function(k) { return params[k] !== undefined && params[k] !== null; })
                    .map(function(k) {
                        return __native_url_encode(k) + '=' + __native_url_encode(String(params[k]));
                    })
                    .join('&');
            }
        });

        // HTML DOM Wrapper (SwiftSoup)
        function wrapElement(handle) {
            if (!handle || handle <= 0) return null;
            return {
                _handle: handle,
                select: function(selector) {
                    const handles = __native_html_select(handle, String(selector ?? ''));
                    return (handles || []).map(wrapElement).filter(Boolean);
                },
                selectFirst: function(selector) {
                    const h = __native_html_select_first(handle, String(selector ?? ''));
                    return wrapElement(h);
                },
                text: function() { return __native_html_text(handle, false); },
                ownText: function() { return __native_html_text(handle, true); },
                html: function() { return __native_html_inner(handle); },
                outerHtml: function() { return __native_html_outer(handle); },
                data: function() { return __native_html_data(handle); },
                attr: function(name) { return __native_html_attr(handle, String(name ?? '')); },
                hasAttr: function(name) { return Boolean(__native_html_has_attr(handle, String(name ?? ''))); },
                absUrl: function(attrName) { return __native_html_abs_url(handle, String(attrName ?? 'href')); },
                tagName: function() { return __native_html_tag(handle); },
                id: function() { return __native_html_id(handle); },
                hasClass: function(cls) { return Boolean(__native_html_has_class(handle, String(cls ?? ''))); },
                parent: function() { return wrapElement(__native_html_parent(handle)); },
                children: function() {
                    const handles = __native_html_children(handle);
                    return (handles || []).map(wrapElement).filter(Boolean);
                },
                nextSibling: function() { return wrapElement(__native_html_next_sibling(handle)); },
                prevSibling: function() { return wrapElement(__native_html_prev_sibling(handle)); }
            };
        }

        globalObj.html = Object.freeze({
            parse: function(rawHtml, baseUrl) {
                return wrapElement(__native_html_parse(String(rawHtml ?? ''), String(baseUrl ?? ''), false));
            },
            parseFragment: function(rawHtml, baseUrl) {
                return wrapElement(__native_html_parse(String(rawHtml ?? ''), String(baseUrl ?? ''), true));
            }
        });

        // Persistent Storage (shared across all features of this packageName)
        globalObj.storage = Object.freeze({
            get: function(key, defaultValue) {
                const fallback = (arguments.length >= 2) ? defaultValue : null;
                const raw = __native_storage_get(String(key));
                if (raw === null || raw === undefined) return fallback;
                try { return JSON.parse(raw); } catch (_) { return fallback; }
            },
            set: function(key, value) {
                if (value === undefined || value === null) {
                    __native_storage_remove(String(key));
                    return;
                }
                __native_storage_set(String(key), JSON.stringify(value));
            },
            remove: function(key) { __native_storage_remove(String(key)); },
            has: function(key) { return Boolean(__native_storage_has(String(key))); },
            keys: function() { return __native_storage_keys() || []; },
            getAll: function() {
                try { return JSON.parse(__native_storage_get_all()); } catch (_) { return {}; }
            },
            clear: function() { __native_storage_clear(); }
        });

        // Cookie Jar (shared across WebView verification, HTTP client, and all features of this packageName)
        globalObj.cookies = Object.freeze({
            get: function(name, targetUrl) {
                const all = __native_cookies_get_all(String(targetUrl ?? '')) || {};
                return Object.prototype.hasOwnProperty.call(all, name) ? all[name] : null;
            },
            getAll: function(targetUrl) {
                return __native_cookies_get_all(String(targetUrl ?? '')) || {};
            },
            getHeader: function(targetUrl) {
                return __native_cookies_get_header(String(targetUrl ?? '')) || '';
            },
            set: function(name, value, options) {
                const opts = (options && typeof options === 'object') ? options : {};
                __native_cookies_set(
                    String(name),
                    String(value ?? ''),
                    String(opts.domain ?? ''),
                    String(opts.path ?? '/'),
                    Boolean(opts.secure ?? false)
                );
            },
            remove: function(name, domain) {
                __native_cookies_remove(String(name), String(domain ?? ''));
            },
            clear: function() {
                __native_cookies_clear();
            }
        });

        // HTTP Client
        function normalizeHttpResponse(rawJson) {
            const parsed = JSON.parse(rawJson);
            const headers = parsed.headers || {};
            return {
                status: parsed.status,
                ok: parsed.ok,
                url: parsed.url,
                headers: headers,
                body: parsed.body || '',
                bodyBase64: parsed.bodyBase64 || '',
                header: function(name) {
                    const target = String(name ?? '').toLowerCase();
                    const keys = Object.keys(headers);
                    for (let i = 0; i < keys.length; i++) {
                        if (keys[i].toLowerCase() === target) return headers[keys[i]];
                    }
                    return null;
                },
                json: function() { return JSON.parse(parsed.body || 'null'); },
                dom: function() { return globalObj.html.parse(parsed.body || '', parsed.url || ''); }
            };
        }

        function requestImpl(options) {
            if (typeof options === 'string') {
                options = { url: options };
            }
            if (!options || typeof options !== 'object') {
                throw new Error('http.request expects an options object or URL string.');
            }
            const req = {
                url: String(options.url ?? ''),
                method: String(options.method ?? 'GET').toUpperCase(),
                headers: Object.assign({}, options.headers || {}),
                params: options.params || null,
                encoding: options.encoding || null,
                timeout: (typeof options.timeout === 'number') ? options.timeout : null,
                followRedirects: (options.followRedirects !== undefined) ? Boolean(options.followRedirects) : true,
                includeCookies: (options.includeCookies !== undefined) ? Boolean(options.includeCookies) : true,
                saveCookies: (options.saveCookies !== undefined) ? Boolean(options.saveCookies) : true
            };

            function hasContentType(hdrs) {
                return Object.keys(hdrs).some(function(k) { return k.toLowerCase() === 'content-type'; });
            }

            if (options.json !== undefined) {
                req.body = JSON.stringify(options.json);
                if (!hasContentType(req.headers)) {
                    req.headers['Content-Type'] = 'application/json; charset=utf-8';
                }
            } else if (options.form && typeof options.form === 'object') {
                req.body = globalObj.url.buildQuery(options.form);
                if (!hasContentType(req.headers)) {
                    req.headers['Content-Type'] = 'application/x-www-form-urlencoded; charset=utf-8';
                }
            } else if (options.body !== undefined && options.body !== null) {
                if (typeof options.body === 'object') {
                    req.body = JSON.stringify(options.body);
                    if (!hasContentType(req.headers)) {
                        req.headers['Content-Type'] = 'application/json; charset=utf-8';
                    }
                } else {
                    req.body = String(options.body);
                }
            } else if (options.bodyBase64) {
                req.bodyBase64 = String(options.bodyBase64);
            }

            const rawResp = __native_http_request(JSON.stringify(req));
            return normalizeHttpResponse(rawResp);
        }

        globalObj.http = Object.freeze({
            request: requestImpl,
            get: function(targetUrl, options) {
                const merged = Object.assign({}, options || {}, { url: targetUrl, method: 'GET' });
                return requestImpl(merged);
            },
            post: function(targetUrl, body, options) {
                const merged = Object.assign({}, options || {}, { url: targetUrl, method: 'POST' });
                if (body !== undefined && body !== null && merged.body === undefined && merged.form === undefined && merged.json === undefined) {
                    if (typeof body === 'object') {
                        merged.form = body;
                    } else {
                        merged.body = String(body);
                    }
                }
                return requestImpl(merged);
            }
        });

        // CommonJS module loader across packaged ZIP files
        const moduleCache = Object.create(null);
        globalObj.__bgm_makeRequire = function(baseDir) {
            return function require(requestedPath) {
                const loaded = __native_read_module(String(requestedPath), String(baseDir || ''));
                if (!loaded) return undefined;
                const fullPath = loaded.path;
                if (Object.prototype.hasOwnProperty.call(moduleCache, fullPath)) {
                    return moduleCache[fullPath].exports;
                }
                const mod = { exports: {} };
                moduleCache[fullPath] = mod;
                const childRequire = globalObj.__bgm_makeRequire(loaded.dir);
                const wrapper = new Function('exports', 'require', 'module', '__filename', '__dirname', loaded.source);
                wrapper(mod.exports, childRequire, mod, fullPath, loaded.dir);
                return mod.exports;
            };
        };

        // Control signals & headless WebView contracts
        const headlessContracts = JSON.parse(__bgm_headless_contracts_json || '{}');
        Object.keys(headlessContracts).forEach(function(k) {
            Object.freeze(headlessContracts[k]);
        });
        Object.freeze(headlessContracts);

        const headlessAPI = Object.freeze({
            stages: Object.freeze({
                SEARCH: 'search',
                EPISODES: 'episodes',
                VIDEO: 'video'
            }),
            contracts: headlessContracts,
            contractFor: function(stage) {
                const key = String(stage ?? '');
                if (!Object.prototype.hasOwnProperty.call(headlessContracts, key)) {
                    throw new Error("Unknown headless WebView stage: '" + key + "'. Expected 'search', 'episodes', or 'video'.");
                }
                return headlessContracts[key];
            }
        });

        const currentStage = (__bgm_current_stage === null || __bgm_current_stage === undefined)
            ? null
            : String(__bgm_current_stage);

        globalObj.bgm = Object.freeze({
            manifest: globalObj.env.manifest,
            stage: currentStage,
            headless: headlessAPI,
            requireCookieVerification: function(reason) {
                __native_require_cookie_verification(String(reason ?? ''));
            },
            invalidateCookiesAndRequireVerification: function(reason) {
                __native_clear_cookies_silent();
                __native_require_cookie_verification(String(reason ?? ''));
            },
            failSearch: function(message) {
                __native_fail_search(String(message ?? ''));
            },
            requestHeadlessWebView: function(options) {
                if (!options || typeof options !== 'object') {
                    throw new Error('bgm.requestHeadlessWebView expects an options object.');
                }
                const payload = {
                    stage: options.stage !== undefined && options.stage !== null ? String(options.stage) : null,
                    script: (typeof options.script === 'string') ? options.script : null,
                    scriptPath: (typeof options.scriptPath === 'string') ? options.scriptPath : null,
                    contract: (options.contract && typeof options.contract === 'object') ? options.contract : null,
                    url: (typeof options.url === 'string') ? options.url : null,
                    method: (typeof options.method === 'string') ? options.method : null,
                    headers: (options.headers && typeof options.headers === 'object') ? options.headers : null,
                    body: (options.body !== undefined && options.body !== null) ? String(options.body) : null,
                    html: (typeof options.html === 'string') ? options.html : null,
                    userAgent: (typeof options.userAgent === 'string') ? options.userAgent : null,
                    injectionTime: (typeof options.injectionTime === 'string') ? options.injectionTime : null,
                    forMainFrameOnly: (options.forMainFrameOnly !== undefined) ? Boolean(options.forMainFrameOnly) : false,
                    timeout: (typeof options.timeout === 'number') ? options.timeout : null,
                    args: (options.args !== undefined) ? options.args : null
                };
                const rawResult = __native_request_headless_webview(JSON.stringify(payload));
                const result = Object.freeze(JSON.parse(rawResult || '{"approved":false,"status":"denied"}'));
                if (!result.approved && typeof options.onDenied === 'function') {
                    options.onDenied(result);
                }
                return result;
            }
        });
    })();
    """#
}
