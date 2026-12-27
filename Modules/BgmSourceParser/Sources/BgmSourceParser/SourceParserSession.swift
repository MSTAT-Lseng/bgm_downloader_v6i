import Foundation

/// High-level runtime session bound to a loaded `SourcePackage` and its dedicated `SourcePersistentStore`.
///
/// Orchestrates all three core search source workflows plus custom extensions:
/// 1. `search(keyword:)` — In-app WebView fallback or native HTML/API search parsing (script handles cookie expiration).
/// 2. `fetchEpisodes(detailURL:)` — In-app WebView fallback or native play-line / group / episode list extraction.
/// 3. `resolveVideo(playPageURL:)` — In-app WebView fallback or native playable stream URL extraction.
public final class SourceParserSession: @unchecked Sendable {
    public let package: SourcePackage
    public let store: SourcePersistentStore
    public let httpTransport: SourceHTTPTransport
    public let htmlBridgeFactory: SourceHTMLBridgeFactory
    public let runtimeConfiguration: SourceJSRuntimeConfiguration

    private let jsRuntime: SourceJSRuntime

    public init(
        package: SourcePackage,
        store: SourcePersistentStore? = nil,
        storageRegistry: SourceStorageRegistry = .shared,
        httpTransport: SourceHTTPTransport = URLSessionSourceHTTPTransport(),
        htmlBridgeFactory: SourceHTMLBridgeFactory = SwiftSoupHTMLBridgeFactory(),
        runtimeConfiguration: SourceJSRuntimeConfiguration = SourceJSRuntimeConfiguration()
    ) throws {
        let resolvedStore: SourcePersistentStore
        if let store {
            resolvedStore = store
        } else {
            resolvedStore = try storageRegistry.store(forPackageName: package.manifest.packageName)
        }
        self.package = package
        self.store = resolvedStore
        self.httpTransport = httpTransport
        self.htmlBridgeFactory = htmlBridgeFactory
        self.runtimeConfiguration = runtimeConfiguration
        self.jsRuntime = SourceJSRuntime(
            package: package,
            store: resolvedStore,
            httpTransport: httpTransport,
            htmlBridgeFactory: htmlBridgeFactory,
            configuration: runtimeConfiguration
        )
    }

    public convenience init(
        zipData: Data,
        store: SourcePersistentStore? = nil,
        storageRegistry: SourceStorageRegistry = .shared,
        httpTransport: SourceHTTPTransport = URLSessionSourceHTTPTransport(),
        htmlBridgeFactory: SourceHTMLBridgeFactory = SwiftSoupHTMLBridgeFactory(),
        runtimeConfiguration: SourceJSRuntimeConfiguration = SourceJSRuntimeConfiguration(),
        validateCompatibility: Bool = true,
        verifyCryptographicSignature: Bool = true
    ) throws {
        let loaded = try SourcePackage.load(
            fromZipData: zipData,
            validateCompatibility: validateCompatibility,
            verifyCryptographicSignature: verifyCryptographicSignature
        )
        try self.init(
            package: loaded,
            store: store,
            storageRegistry: storageRegistry,
            httpTransport: httpTransport,
            htmlBridgeFactory: htmlBridgeFactory,
            runtimeConfiguration: runtimeConfiguration
        )
    }

    public convenience init(
        zipFileURL: URL,
        store: SourcePersistentStore? = nil,
        storageRegistry: SourceStorageRegistry = .shared,
        httpTransport: SourceHTTPTransport = URLSessionSourceHTTPTransport(),
        htmlBridgeFactory: SourceHTMLBridgeFactory = SwiftSoupHTMLBridgeFactory(),
        runtimeConfiguration: SourceJSRuntimeConfiguration = SourceJSRuntimeConfiguration(),
        validateCompatibility: Bool = true,
        verifyCryptographicSignature: Bool = true
    ) throws {
        let loaded = try SourcePackage.load(
            fromZipURL: zipFileURL,
            validateCompatibility: validateCompatibility,
            verifyCryptographicSignature: verifyCryptographicSignature
        )
        try self.init(
            package: loaded,
            store: store,
            storageRegistry: storageRegistry,
            httpTransport: httpTransport,
            htmlBridgeFactory: htmlBridgeFactory,
            runtimeConfiguration: runtimeConfiguration
        )
    }

    // MARK: - Capability & WebView Fallback Helpers

    /// Whether this module parses search results natively rather than falling back to the in-app WebView.
    public var supportsNativeSearch: Bool {
        package.manifest.features.search.supportsNativeSearch
    }

    /// Whether this module parses episode catalogs natively rather than falling back to the in-app WebView.
    public var supportsNativeEpisodes: Bool {
        package.manifest.features.episodes?.supportsNativeEpisodes == true
    }

    /// Whether this module resolves playable video streams natively rather than falling back to the in-app WebView.
    public var supportsNativeVideo: Bool {
        package.manifest.features.video?.supportsNativeVideo == true
    }

    /// Returns the module's packaged WebView user scripts (ad-blocking, beautification, etc.) active for `stage`.
    public func webViewUserScripts(for stage: SourceWebViewFallbackStage) -> [SourceWebViewUserScript] {
        package.webViewScripts(for: stage)
    }

    /// Builds the in-app WebView navigation action for `detailURL` when native episode parsing is not enabled.
    public func makeEpisodesWebViewAction(detailURL: URL) -> SourceBrowserNavigationAction {
        let episodesConfig = package.manifest.features.episodes
        let ua = effectiveUserAgent(featureOverride: episodesConfig?.userAgent)
        var headers = episodesConfig?.headers ?? [:]
        if !headers.keys.contains(where: { $0.caseInsensitiveCompare("User-Agent") == .orderedSame }) {
            headers["User-Agent"] = ua
        }
        return SourceBrowserNavigationAction(url: detailURL, method: .get, headers: headers)
    }

    /// Builds the in-app WebView navigation action for `playPageURL` when native video parsing is not enabled.
    public func makeVideoWebViewAction(playPageURL: URL) -> SourceBrowserNavigationAction {
        let videoConfig = package.manifest.features.video
        let ua = effectiveUserAgent(featureOverride: videoConfig?.userAgent)
        var headers = videoConfig?.headers ?? [:]
        if !headers.keys.contains(where: { $0.caseInsensitiveCompare("User-Agent") == .orderedSame }) {
            headers["User-Agent"] = ua
        }
        return SourceBrowserNavigationAction(url: playPageURL, method: .get, headers: headers)
    }

    // MARK: - Cookie Verification

    /// Builds the `SourceCookieChallenge` descriptor for presenting a verification WebView.
    public func makeCookieChallenge(reason: String? = nil) throws -> SourceCookieChallenge {
        let searchConfig = package.manifest.features.search
        guard let verification = searchConfig.cookieVerification else {
            throw SourceParserError.cookieVerificationNotConfigured
        }
        let ua = effectiveUserAgent(featureOverride: searchConfig.userAgent)
        return SourceCookieChallenge(
            packageName: package.manifest.packageName,
            sourceName: package.manifest.name,
            verificationURL: verification.url,
            userAgent: ua,
            reason: reason
        )
    }

    /// Resolves an optional module-customized user-facing message for a search failure or non-result state.
    ///
    /// Priority order:
    /// 1. Explicit dynamic JS message produced during search (e.g. `bgm.failSearch(...)`, `{ items: [], message }`,
    ///    or `challenge.reason` on initial cookie verification).
    /// 2. Optional JS hook function (`features.search.failureMessageFunction`, or `"formatSearchFailure"` by convention).
    /// 3. Static text configured in `manifest.yaml` under `features.search.messages.<reason>`.
    /// 4. Returns `nil` if the module does not customize the message so the UI falls back to its built-in default copy.
    public func resolveSearchFailureMessage(
        reason: SourceSearchFailureReason,
        keyword: String,
        explicitMessage: String? = nil,
        challengeReason: String? = nil,
        error: Error? = nil,
        defaultMessage: String? = nil
    ) async -> String? {
        if let explicit = Self.nonEmptyTrimmed(explicitMessage) {
            return explicit
        }

        let searchConfig = package.manifest.features.search
        if package.entryScriptSource != nil {
            let hookName = searchConfig.failureMessageFunction ?? "formatSearchFailure"
            let ua = effectiveUserAgent(featureOverride: searchConfig.userAgent)
            let errorCode = error.map(Self.diagnosticErrorCode(for:))
            let errorMessage = Self.nonEmptyTrimmed(error?.localizedDescription ?? challengeReason)
            let ctx: SourceValue = .object([
                "reason": .string(reason.rawValue),
                "keyword": .string(keyword),
                "errorCode": errorCode.map(SourceValue.string) ?? .null,
                "errorMessage": errorMessage.map(SourceValue.string) ?? .null,
                "defaultMessage": defaultMessage.map(SourceValue.string) ?? .null,
            ])

            if let execution = try? await jsRuntime.invokeOptional(
                functionName: hookName,
                argument: ctx,
                effectiveUserAgent: ua
            ) {
                switch execution {
                case .value(let val):
                    if let text = Self.nonEmptyTrimmed(val.stringValue) {
                        return text
                    }
                    if let obj = val.objectValue,
                       let text = Self.nonEmptyTrimmed((obj["message"] ?? obj["text"])?.coercedStringValue) {
                        return text
                    }
                case .searchFailed(let message):
                    if let text = Self.nonEmptyTrimmed(message) {
                        return text
                    }
                case .cookieVerificationRequested(let challengeText):
                    if let text = Self.nonEmptyTrimmed(challengeText) {
                        return text
                    }
                case .headlessWebViewRequested:
                    break
                }
            }
        }

        return searchConfig.messages.message(for: reason)
    }

    // MARK: - Feature 1: Search

    /// Executes Feature 1 (`search`) for `keyword`.
    /// Cookie validity or expiration is handled directly by the module's `parseSearch` script
    /// (which may trigger verification via `bgm.requireCookieVerification` / `bgm.invalidateCookiesAndRequireVerification`).
    public func search(keyword: String) async throws -> SourceSearchOutcome {
        let searchConfig = package.manifest.features.search
        let packageName = package.manifest.packageName
        let ua = effectiveUserAgent(featureOverride: searchConfig.userAgent)
        let action = try searchConfig.request.buildAction(keyword: keyword, effectiveUserAgent: ua)
        BgmSourceParser.logger.i("[\(packageName)] Starting search (keyword=\(keyword), native=\(searchConfig.supportsNativeSearch))")

        guard searchConfig.supportsNativeSearch else {
            BgmSourceParser.logger.v("[\(packageName)] Opening search in browser: \(action.url.absoluteString)")
            return .openInBrowser(action)
        }

        let fetched: SourceHTTPResponseData?
        if searchConfig.skipInitialFetch {
            fetched = nil
        } else {
            fetched = try await performInitialFetch(
                url: action.url,
                method: action.method.rawValue,
                headers: action.headers,
                body: action.body,
                preferredEncoding: searchConfig.request.encoding,
                userAgent: ua
            )
        }

        let baseURL = fetched?.finalURL ?? action.url
        let ctx = makeSearchContext(
            keyword: keyword,
            action: action,
            response: fetched,
            userAgent: ua
        )

        let execution = try await jsRuntime.invoke(
            functionName: searchConfig.function,
            argument: ctx,
            effectiveUserAgent: ua,
            stageContext: SourceJSStageContext(stage: .search, defaultAction: action)
        )

        switch execution {
        case .cookieVerificationRequested(let reason):
            if searchConfig.cookieVerification != nil {
                return .requiresCookieVerification(try makeCookieChallenge(reason: reason))
            }
            throw SourceParserError.cookieVerificationNotConfigured

        case .searchFailed(let message):
            BgmSourceParser.logger.w("[\(packageName)] Search reported module failure: \(message)")
            return .failure(reason: .error, message: message)

        case .headlessWebViewRequested(let request):
            let output = try await executeHeadlessWebView(request)
            switch output {
            case .cookieVerificationRequested(let reason):
                if searchConfig.cookieVerification != nil {
                    return .requiresCookieVerification(try makeCookieChallenge(reason: reason))
                }
                throw SourceParserError.cookieVerificationNotConfigured

            case .searchFailed(let message):
                BgmSourceParser.logger.w("[\(packageName)] Search headless WebView reported failure: \(message)")
                return .failure(reason: .error, message: message)

            case .resolved(let rawResult, let finalURL):
                let fnLabel = "\(searchConfig.function)[headlessWebView]"
                let decoded = try Self.decodeSearchResult(
                    from: rawResult,
                    baseURL: finalURL,
                    functionName: fnLabel
                )
                if let items = decoded.items {
                    if items.isEmpty, let customMessage = decoded.message {
                        BgmSourceParser.logger.i("[\(packageName)] Headless WebView search returned 0 results with custom message")
                        return .failure(reason: .empty, message: customMessage)
                    }
                    BgmSourceParser.logger.i("[\(packageName)] Headless WebView search completed: \(items.count) results")
                    return .results(items)
                }
                if let customMessage = decoded.message {
                    BgmSourceParser.logger.w("[\(packageName)] Headless WebView search returned failure message: \(customMessage)")
                    return .failure(reason: .error, message: customMessage)
                }
                throw SourceParserError.invalidScriptOutput(
                    function: fnLabel,
                    message: "Expected an array of search items, { items: [...], message? }, or { message }."
                )
            }

        case .value(let rawResult):
            let decoded = try Self.decodeSearchResult(
                from: rawResult,
                baseURL: baseURL,
                functionName: searchConfig.function
            )
            if let items = decoded.items {
                if items.isEmpty, let customMessage = decoded.message {
                    BgmSourceParser.logger.i("[\(packageName)] Search returned 0 results with custom message")
                    return .failure(reason: .empty, message: customMessage)
                }
                BgmSourceParser.logger.i("[\(packageName)] Search completed: \(items.count) results")
                return .results(items)
            }
            if let customMessage = decoded.message {
                BgmSourceParser.logger.w("[\(packageName)] Search returned failure message: \(customMessage)")
                return .failure(reason: .error, message: customMessage)
            }
            throw SourceParserError.invalidScriptOutput(
                function: searchConfig.function,
                message: "Expected an array of search items, { items: [...], message? }, or { message }."
            )
        }
    }

    // MARK: - Feature 2: Episode List

    /// Executes Feature 2 (`episodes`) for a `detailURL` returned by Feature 1.
    /// Falls back to `.openInBrowser` (in-app WebView) when `features.episodes` is omitted or `supportsNativeEpisodes == false`.
    public func fetchEpisodes(detailURL: URL) async throws -> SourceEpisodesOutcome {
        let episodesConfig = package.manifest.features.episodes
        let supportsNative = episodesConfig?.supportsNativeEpisodes == true
        let packageName = package.manifest.packageName
        BgmSourceParser.logger.i("[\(packageName)] Fetching episodes (url=\(detailURL.absoluteString), native=\(supportsNative))")

        let fallbackAction = makeEpisodesWebViewAction(detailURL: detailURL)
        guard let episodesConfig, supportsNative else {
            BgmSourceParser.logger.v("[\(packageName)] Falling back to in-app WebView for episodes: \(detailURL.absoluteString)")
            return .openInBrowser(fallbackAction)
        }

        let ua = effectiveUserAgent(featureOverride: episodesConfig.userAgent)
        let headers = fallbackAction.headers

        let fetched: SourceHTTPResponseData?
        if episodesConfig.skipInitialFetch {
            fetched = nil
        } else {
            fetched = try await performInitialFetch(
                url: detailURL,
                method: "GET",
                headers: headers,
                body: nil,
                preferredEncoding: episodesConfig.encoding,
                userAgent: ua
            )
        }

        let baseURL = fetched?.finalURL ?? detailURL
        let ctx = makePageContext(
            primaryKey: "detailUrl",
            inputURL: detailURL,
            response: fetched,
            userAgent: ua
        )

        let execution = try await jsRuntime.invoke(
            functionName: episodesConfig.function,
            argument: ctx,
            effectiveUserAgent: ua,
            stageContext: SourceJSStageContext(stage: .episodes, defaultAction: fallbackAction)
        )

        switch execution {
        case .cookieVerificationRequested(let reason):
            return .requiresCookieVerification(try makeCookieChallenge(reason: reason))

        case .searchFailed(let message):
            throw SourceParserError.scriptExecutionFailed(
                function: episodesConfig.function,
                message: message
            )

        case .headlessWebViewRequested(let request):
            let output = try await executeHeadlessWebView(request)
            switch output {
            case .cookieVerificationRequested(let reason):
                return .requiresCookieVerification(try makeCookieChallenge(reason: reason))

            case .searchFailed(let message):
                throw SourceParserError.headlessWebViewExecutionFailed(
                    stage: .episodes,
                    message: message
                )

            case .resolved(let rawResult, let finalURL):
                let catalog = try Self.decodeEpisodeCatalog(
                    from: rawResult,
                    baseURL: finalURL,
                    functionName: "\(episodesConfig.function)[headlessWebView]"
                )
                let episodeCount = catalog.lines.reduce(0) { total, line in
                    total + line.groups.reduce(0) { $0 + $1.episodes.count }
                }
                BgmSourceParser.logger.i("[\(packageName)] Headless WebView fetched episodes: \(catalog.lines.count) lines, \(episodeCount) episodes")
                return .catalog(catalog)
            }

        case .value(let rawResult):
            let catalog = try Self.decodeEpisodeCatalog(
                from: rawResult,
                baseURL: baseURL,
                functionName: episodesConfig.function
            )
            let episodeCount = catalog.lines.reduce(0) { total, line in
                total + line.groups.reduce(0) { $0 + $1.episodes.count }
            }
            BgmSourceParser.logger.i("[\(packageName)] Fetched episodes: \(catalog.lines.count) lines, \(episodeCount) episodes")
            return .catalog(catalog)
        }
    }

    // MARK: - Feature 3: Video URL

    /// Executes Feature 3 (`video`) for a `playPageURL` returned by Feature 2.
    /// Falls back to `.openInBrowser` (in-app WebView) when `features.video` is omitted or `supportsNativeVideo == false`.
    public func resolveVideo(playPageURL: URL) async throws -> SourceVideoOutcome {
        let videoConfig = package.manifest.features.video
        let supportsNative = videoConfig?.supportsNativeVideo == true
        let packageName = package.manifest.packageName
        BgmSourceParser.logger.i("[\(packageName)] Resolving video (url=\(playPageURL.absoluteString), native=\(supportsNative))")

        let fallbackAction = makeVideoWebViewAction(playPageURL: playPageURL)
        guard let videoConfig, supportsNative else {
            BgmSourceParser.logger.v("[\(packageName)] Falling back to in-app WebView for video: \(playPageURL.absoluteString)")
            return .openInBrowser(fallbackAction)
        }

        let ua = effectiveUserAgent(featureOverride: videoConfig.userAgent)
        let headers = fallbackAction.headers

        let fetched: SourceHTTPResponseData?
        if videoConfig.skipInitialFetch {
            fetched = nil
        } else {
            fetched = try await performInitialFetch(
                url: playPageURL,
                method: "GET",
                headers: headers,
                body: nil,
                preferredEncoding: videoConfig.encoding,
                userAgent: ua
            )
        }

        let baseURL = fetched?.finalURL ?? playPageURL
        let ctx = makePageContext(
            primaryKey: "playPageUrl",
            inputURL: playPageURL,
            response: fetched,
            userAgent: ua
        )

        let execution = try await jsRuntime.invoke(
            functionName: videoConfig.function,
            argument: ctx,
            effectiveUserAgent: ua,
            stageContext: SourceJSStageContext(stage: .video, defaultAction: fallbackAction)
        )

        switch execution {
        case .cookieVerificationRequested(let reason):
            return .requiresCookieVerification(try makeCookieChallenge(reason: reason))

        case .searchFailed(let message):
            throw SourceParserError.scriptExecutionFailed(
                function: videoConfig.function,
                message: message
            )

        case .headlessWebViewRequested(let request):
            let output = try await executeHeadlessWebView(request)
            switch output {
            case .cookieVerificationRequested(let reason):
                return .requiresCookieVerification(try makeCookieChallenge(reason: reason))

            case .searchFailed(let message):
                throw SourceParserError.headlessWebViewExecutionFailed(
                    stage: .video,
                    message: message
                )

            case .resolved(let rawResult, let finalURL):
                let stream = try Self.decodeVideoStream(
                    from: rawResult,
                    baseURL: finalURL,
                    functionName: "\(videoConfig.function)[headlessWebView]"
                )
                BgmSourceParser.logger.i("[\(packageName)] Headless WebView resolved video stream: \(stream.url.absoluteString)")
                return .stream(stream)
            }

        case .value(let rawResult):
            let stream = try Self.decodeVideoStream(
                from: rawResult,
                baseURL: baseURL,
                functionName: videoConfig.function
            )
            BgmSourceParser.logger.i("[\(packageName)] Resolved video stream: \(stream.url.absoluteString)")
            return .stream(stream)
        }
    }

    // MARK: - Extensible Custom Features

    /// Invokes a custom extension feature declared under `features.<featureName>`.
    public func executeExtension(
        featureName: String,
        input: SourceValue = .null
    ) async throws -> SourceValue {
        guard let ext = package.manifest.features.extensions[featureName] else {
            throw SourceParserError.featureNotConfigured(featureName)
        }
        let ua = effectiveUserAgent(featureOverride: ext.userAgent)
        let execution = try await jsRuntime.invoke(
            functionName: ext.function,
            argument: input,
            effectiveUserAgent: ua
        )
        switch execution {
        case .cookieVerificationRequested:
            throw SourceParserError.scriptExecutionFailed(
                function: ext.function,
                message: "Cookie verification was requested during custom extension execution."
            )
        case .searchFailed(let message):
            throw SourceParserError.scriptExecutionFailed(
                function: ext.function,
                message: message
            )
        case .headlessWebViewRequested:
            throw SourceParserError.scriptExecutionFailed(
                function: ext.function,
                message: "Headless WebView is only available in native 'search', 'episodes', and 'video' stages."
            )
        case .value(let value):
            return value
        }
    }

    // MARK: - Private HTTP, Headless WebView & Context Builders

    private func executeHeadlessWebView(
        _ request: SourceHeadlessWebViewRequest
    ) async throws -> SourceHeadlessWebViewOutput {
        let executor: any SourceHeadlessWebViewExecutor =
            runtimeConfiguration.headlessWebViewExecutor ?? WKSourceHeadlessWebViewExecutor()
        return try await executor.execute(request, store: store)
    }

    private func effectiveUserAgent(featureOverride: String?) -> String {
        featureOverride ?? package.manifest.userAgent ?? BgmSourceParser.defaultUserAgent
    }

    private func performInitialFetch(
        url: URL,
        method: String,
        headers: [String: String],
        body: Data?,
        preferredEncoding: String?,
        userAgent: String
    ) async throws -> SourceHTTPResponseData {
        var mergedHeaders = headers
        if !mergedHeaders.keys.contains(where: { $0.caseInsensitiveCompare("User-Agent") == .orderedSame }) {
            mergedHeaders["User-Agent"] = userAgent
        }
        if !mergedHeaders.keys.contains(where: { $0.caseInsensitiveCompare("Cookie") == .orderedSame }),
           let cookieHeader = store.cookieHeader(for: url) {
            mergedHeaders["Cookie"] = cookieHeader
        }

        let spec = SourceHTTPRequestSpec(
            url: url,
            method: method,
            headers: mergedHeaders,
            body: body,
            preferredEncoding: preferredEncoding,
            timeoutInterval: runtimeConfiguration.defaultRequestTimeout,
            followRedirects: true
        )

        let transport = httpTransport
        let storeRef = store
        return try await Task.detached(priority: .userInitiated) {
            let response = try transport.send(spec)
            let setCookies = HTTPCookie.cookies(
                withResponseHeaderFields: response.headers,
                for: response.finalURL
            )
            if !setCookies.isEmpty {
                try? storeRef.saveHTTPCookies(setCookies)
            }
            return response
        }.value
    }

    private func makeSearchContext(
        keyword: String,
        action: SourceBrowserNavigationAction,
        response: SourceHTTPResponseData?,
        userAgent: String
    ) -> SourceValue {
        var reqHeaders: [String: SourceValue] = [:]
        for (k, v) in action.headers { reqHeaders[k] = .string(v) }

        var reqParams: [String: SourceValue] = [:]
        for (k, v) in action.parameters { reqParams[k] = .string(v) }

        var respHeaders: [String: SourceValue] = [:]
        if let response {
            for (k, v) in response.headers { respHeaders[k] = .string(v) }
        }

        return .object([
            "keyword": .string(keyword),
            "url": .string((response?.finalURL ?? action.url).absoluteString),
            "status": .int(response?.statusCode ?? 0),
            "headers": .object(respHeaders),
            "html": .string(response?.decodedBody ?? ""),
            "userAgent": .string(userAgent),
            "request": .object([
                "url": .string(action.url.absoluteString),
                "method": .string(action.method.rawValue),
                "headers": .object(reqHeaders),
                "parameters": .object(reqParams),
            ]),
        ])
    }

    private func makePageContext(
        primaryKey: String,
        inputURL: URL,
        response: SourceHTTPResponseData?,
        userAgent: String
    ) -> SourceValue {
        var respHeaders: [String: SourceValue] = [:]
        if let response {
            for (k, v) in response.headers { respHeaders[k] = .string(v) }
        }
        return .object([
            primaryKey: .string(inputURL.absoluteString),
            "url": .string((response?.finalURL ?? inputURL).absoluteString),
            "status": .int(response?.statusCode ?? 0),
            "headers": .object(respHeaders),
            "html": .string(response?.decodedBody ?? ""),
            "userAgent": .string(userAgent),
        ])
    }

    // MARK: - Script Output Decoders

    static func decodeSearchResult(
        from value: SourceValue,
        baseURL: URL,
        functionName: String
    ) throws -> (items: [SourceSearchItem]?, message: String?) {
        if let arr = value.arrayValue {
            let items = try decodeSearchItemList(arr, baseURL: baseURL, functionName: functionName)
            return (items, nil)
        }
        guard let obj = value.objectValue else {
            throw SourceParserError.invalidScriptOutput(
                function: functionName,
                message: "Expected an array of search items (or { items: [...], message? })."
            )
        }
        let message = nonEmptyTrimmed((obj["message"] ?? obj["error"] ?? obj["emptyMessage"])?.coercedStringValue)
        if let arr = (obj["items"] ?? obj["results"])?.arrayValue {
            let items = try decodeSearchItemList(arr, baseURL: baseURL, functionName: functionName)
            return (items, message)
        }
        if let message {
            return (nil, message)
        }
        throw SourceParserError.invalidScriptOutput(
            function: functionName,
            message: "Expected an array of search items (or { items: [...], message? } / { message })."
        )
    }

    static func decodeSearchItems(
        from value: SourceValue,
        baseURL: URL,
        functionName: String
    ) throws -> [SourceSearchItem] {
        let decoded = try decodeSearchResult(from: value, baseURL: baseURL, functionName: functionName)
        guard let items = decoded.items else {
            throw SourceParserError.invalidScriptOutput(
                function: functionName,
                message: "Expected an array of search items (or { items: [...] })."
            )
        }
        return items
    }

    private static func decodeSearchItemList(
        _ rawList: [SourceValue],
        baseURL: URL,
        functionName: String
    ) throws -> [SourceSearchItem] {
        var items: [SourceSearchItem] = []
        items.reserveCapacity(rawList.count)

        for (idx, element) in rawList.enumerated() {
            guard let obj = element.objectValue else {
                throw SourceParserError.invalidScriptOutput(
                    function: functionName,
                    message: "Search item at index \(idx) must be an object."
                )
            }
            guard let title = obj["title"]?.coercedStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty else {
                throw SourceParserError.invalidScriptOutput(
                    function: functionName,
                    message: "Search item at index \(idx) is missing a non-empty 'title'."
                )
            }
            let rawLink = (obj["detailUrl"] ?? obj["detailURL"] ?? obj["url"])?.coercedStringValue
            guard let rawLink,
                  let resolvedURL = SourceURLResolver.resolve(rawLink, baseURL: baseURL) else {
                throw SourceParserError.invalidScriptOutput(
                    function: functionName,
                    message: "Search item '\(title)' at index \(idx) has an invalid or missing 'detailUrl'."
                )
            }
            items.append(SourceSearchItem(title: title, detailURL: resolvedURL))
        }
        return items
    }

    static func decodeEpisodeCatalog(
        from value: SourceValue,
        baseURL: URL,
        functionName: String
    ) throws -> SourceEpisodeCatalog {
        // Shape 1: Direct flat array of episodes `[ { title, playPageUrl }, ... ]`
        if let flatArray = value.arrayValue {
            let episodes = try decodeEpisodeArray(flatArray, baseURL: baseURL, functionName: functionName)
            let group = SourceEpisodeGroup(name: nil, episodes: episodes)
            let line = SourcePlayLine(name: nil, groups: [group])
            return SourceEpisodeCatalog(lines: episodes.isEmpty ? [] : [line])
        }

        guard let root = value.objectValue else {
            throw SourceParserError.invalidScriptOutput(
                function: functionName,
                message: "Expected an object ({ lines }, { groups }, or { episodes }) or an episode array."
            )
        }

        // Shape 2: `{ lines: [ ... ] }` (also supports alias `routes`)
        if let linesArray = (root["lines"] ?? root["routes"])?.arrayValue {
            var lines: [SourcePlayLine] = []
            lines.reserveCapacity(linesArray.count)

            for (lineIdx, lineVal) in linesArray.enumerated() {
                guard let lineObj = lineVal.objectValue else {
                    throw SourceParserError.invalidScriptOutput(
                        function: functionName,
                        message: "Play line at index \(lineIdx) must be an object."
                    )
                }
                let lineName = nonEmptyTrimmed(lineObj["name"]?.coercedStringValue)

                if let groupsArray = lineObj["groups"]?.arrayValue {
                    let groups = try decodeGroupsArray(groupsArray, baseURL: baseURL, functionName: functionName)
                    lines.append(SourcePlayLine(name: lineName, groups: groups))
                } else if let episodesArray = lineObj["episodes"]?.arrayValue {
                    let episodes = try decodeEpisodeArray(episodesArray, baseURL: baseURL, functionName: functionName)
                    lines.append(SourcePlayLine(name: lineName, groups: [SourceEpisodeGroup(name: nil, episodes: episodes)]))
                } else {
                    throw SourceParserError.invalidScriptOutput(
                        function: functionName,
                        message: "Play line at index \(lineIdx) must contain either 'groups' or 'episodes'."
                    )
                }
            }
            return SourceEpisodeCatalog(lines: lines)
        }

        // Shape 3: `{ groups: [ ... ] }` (no play lines)
        if let groupsArray = root["groups"]?.arrayValue {
            let groups = try decodeGroupsArray(groupsArray, baseURL: baseURL, functionName: functionName)
            let lines = groups.isEmpty ? [] : [SourcePlayLine(name: nil, groups: groups)]
            return SourceEpisodeCatalog(lines: lines)
        }

        // Shape 4: `{ episodes: [ ... ] }` (no play lines and no groups)
        if let episodesArray = root["episodes"]?.arrayValue {
            let episodes = try decodeEpisodeArray(episodesArray, baseURL: baseURL, functionName: functionName)
            let lines = episodes.isEmpty ? [] : [SourcePlayLine(name: nil, groups: [SourceEpisodeGroup(name: nil, episodes: episodes)])]
            return SourceEpisodeCatalog(lines: lines)
        }

        throw SourceParserError.invalidScriptOutput(
            function: functionName,
            message: "Episode output object must specify 'lines', 'groups', or 'episodes'."
        )
    }

    private static func decodeGroupsArray(
        _ array: [SourceValue],
        baseURL: URL,
        functionName: String
    ) throws -> [SourceEpisodeGroup] {
        var groups: [SourceEpisodeGroup] = []
        groups.reserveCapacity(array.count)
        for (groupIdx, groupVal) in array.enumerated() {
            guard let groupObj = groupVal.objectValue else {
                throw SourceParserError.invalidScriptOutput(
                    function: functionName,
                    message: "Episode group at index \(groupIdx) must be an object."
                )
            }
            let groupName = nonEmptyTrimmed(groupObj["name"]?.coercedStringValue)
            guard let episodesArray = groupObj["episodes"]?.arrayValue else {
                throw SourceParserError.invalidScriptOutput(
                    function: functionName,
                    message: "Episode group at index \(groupIdx) is missing an 'episodes' array."
                )
            }
            let episodes = try decodeEpisodeArray(episodesArray, baseURL: baseURL, functionName: functionName)
            groups.append(SourceEpisodeGroup(name: groupName, episodes: episodes))
        }
        return groups
    }

    private static func decodeEpisodeArray(
        _ array: [SourceValue],
        baseURL: URL,
        functionName: String
    ) throws -> [SourceEpisode] {
        var episodes: [SourceEpisode] = []
        episodes.reserveCapacity(array.count)

        for (epIdx, epVal) in array.enumerated() {
            guard let epObj = epVal.objectValue else {
                throw SourceParserError.invalidScriptOutput(
                    function: functionName,
                    message: "Episode at index \(epIdx) must be an object."
                )
            }
            guard let title = nonEmptyTrimmed(epObj["title"]?.coercedStringValue ?? epObj["name"]?.coercedStringValue) else {
                throw SourceParserError.invalidScriptOutput(
                    function: functionName,
                    message: "Episode at index \(epIdx) is missing a non-empty 'title'."
                )
            }
            let rawLink = (epObj["playPageUrl"] ?? epObj["playPageURL"] ?? epObj["url"])?.coercedStringValue
            guard let rawLink,
                  let resolvedURL = SourceURLResolver.resolve(rawLink, baseURL: baseURL) else {
                throw SourceParserError.invalidScriptOutput(
                    function: functionName,
                    message: "Episode '\(title)' at index \(epIdx) has an invalid or missing 'playPageUrl'."
                )
            }
            episodes.append(SourceEpisode(title: title, playPageURL: resolvedURL))
        }
        return episodes
    }

    static func decodeVideoStream(
        from value: SourceValue,
        baseURL: URL,
        functionName: String
    ) throws -> SourceVideoStream {
        if let rawURL = nonEmptyTrimmed(value.stringValue) {
            guard let resolved = SourceURLResolver.resolve(rawURL, baseURL: baseURL) else {
                throw SourceParserError.invalidScriptOutput(
                    function: functionName,
                    message: "Returned video URL '\(rawURL)' is invalid."
                )
            }
            return SourceVideoStream(url: resolved)
        }

        if let obj = value.objectValue {
            let rawURL = nonEmptyTrimmed((obj["url"] ?? obj["videoUrl"] ?? obj["videoURL"])?.coercedStringValue)
            guard let rawURL,
                  let resolved = SourceURLResolver.resolve(rawURL, baseURL: baseURL) else {
                throw SourceParserError.invalidScriptOutput(
                    function: functionName,
                    message: "Video output object must contain a valid 'url' string."
                )
            }
            var headers: [String: String] = [:]
            if let hdrObj = obj["headers"]?.objectValue {
                for (k, v) in hdrObj {
                    if let text = v.coercedStringValue {
                        headers[k] = text
                    }
                }
            }
            return SourceVideoStream(url: resolved, headers: headers)
        }

        throw SourceParserError.invalidScriptOutput(
            function: functionName,
            message: "Expected a playable URL string or { url, headers? } object."
        )
    }

    private static func diagnosticErrorCode(for error: Error) -> String {
        guard let parserError = error as? SourceParserError else {
            return "UNKNOWN"
        }
        switch parserError {
        case .networkFailure: return "NETWORK_ERROR"
        case .httpRequestLimitExceeded: return "HTTP_LIMIT"
        case .scriptExecutionFailed: return "SCRIPT_ERROR"
        case .invalidScriptOutput: return "INVALID_OUTPUT"
        case .invalidRequestConfiguration: return "INVALID_REQUEST"
        case .featureNotConfigured: return "UNSUPPORTED_FEATURE"
        case .cookieVerificationNotConfigured: return "COOKIE_UNCONFIGURED"
        case .storageFailure: return "STORAGE_ERROR"
        case .headlessWebViewExecutionFailed: return "HEADLESS_ERROR"
        case .headlessWebViewTimedOut: return "HEADLESS_TIMEOUT"
        default: return "PARSER_ERROR"
        }
    }

    private static func nonEmptyTrimmed(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
