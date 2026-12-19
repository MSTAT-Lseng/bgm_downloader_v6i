import Foundation

/// HTTP method supported by search source request templates and browser navigation actions.
public enum SourceHTTPMethod: String, Codable, Equatable, Sendable {
    case get = "GET"
    case post = "POST"
}

/// Request body encoding for `POST` templates.
public enum SourceBodyEncoding: String, Codable, Equatable, Sendable {
    case form
    case json
    case raw
}

/// Publisher signature metadata declared in `manifest.yaml`.
///
/// Supports two modes:
/// 1. `.token(String)`: Publisher fingerprint/token string pinned across updates.
/// 2. `.ed25519(publicKey: String, signature: String?)`: Cryptographic Ed25519 public key (Base64 or hex,
///    either 32-byte raw or 44-byte SPKI DER), verified against either a detached `SIGNATURE` file in the ZIP
///    or an inline `signature` value.
public enum SourceSignatureInfo: Equatable, Sendable {
    case token(String)
    case ed25519(publicKey: String, signature: String?)
}

/// Declarative HTTP request template used for search requests (both browser-jump and native fetch modes).
public struct SourceRequestTemplate: Equatable, Sendable {
    public let urlTemplate: String
    public let method: SourceHTTPMethod
    public let keywordParam: String?
    public let extraParams: [String: String]
    public let bodyEncoding: SourceBodyEncoding
    public let bodyTemplate: String?
    public let headers: [String: String]
    public let encoding: String?

    public init(
        urlTemplate: String,
        method: SourceHTTPMethod = .get,
        keywordParam: String? = nil,
        extraParams: [String: String] = [:],
        bodyEncoding: SourceBodyEncoding = .form,
        bodyTemplate: String? = nil,
        headers: [String: String] = [:],
        encoding: String? = nil
    ) {
        self.urlTemplate = urlTemplate
        self.method = method
        self.keywordParam = keywordParam
        self.extraParams = extraParams
        self.bodyEncoding = bodyEncoding
        self.bodyTemplate = bodyTemplate
        self.headers = headers
        self.encoding = encoding
    }
}

/// Cookie verification settings declared under `features.search.cookieVerification`.
public struct SourceCookieVerificationConfig: Equatable, Sendable {
    public let url: URL
    public let checkFunction: String

    public init(url: URL, checkFunction: String = "verifyCookie") {
        self.url = url
        self.checkFunction = checkFunction
    }
}

/// Category of a search failure or non-result state for customizing user-facing search feedback messages.
public enum SourceSearchFailureReason: String, Codable, CaseIterable, Equatable, Sendable {
    /// Search completed without error, but returned zero items.
    case empty
    /// Search requires interactive cookie/captcha verification before proceeding.
    case cookieVerification
    /// Search still requires cookie verification immediately after a verification attempt.
    case cookieVerificationRetry
    /// Search failed due to a network error, script error, invalid output, or explicit module failure.
    case error
}

/// Optional static user-facing messages configured under `features.search.messages` in `manifest.yaml`.
public struct SourceSearchMessagesConfig: Equatable, Sendable {
    public let empty: String?
    public let cookieVerification: String?
    public let cookieVerificationRetry: String?
    public let error: String?

    public init(
        empty: String? = nil,
        cookieVerification: String? = nil,
        cookieVerificationRetry: String? = nil,
        error: String? = nil
    ) {
        self.empty = empty
        self.cookieVerification = cookieVerification
        self.cookieVerificationRetry = cookieVerificationRetry
        self.error = error
    }

    public func message(for reason: SourceSearchFailureReason) -> String? {
        switch reason {
        case .empty: return empty
        case .cookieVerification: return cookieVerification
        case .cookieVerificationRetry: return cookieVerificationRetry
        case .error: return error
        }
    }
}

/// Feature 1 configuration: Search (`features.search`, required for all modules).
public struct SourceSearchFeatureConfig: Equatable, Sendable {
    public let supportsNativeSearch: Bool
    public let requiresCookieVerification: Bool
    public let userAgent: String?
    public let request: SourceRequestTemplate
    public let cookieVerification: SourceCookieVerificationConfig?
    public let skipInitialFetch: Bool
    public let function: String
    /// Optional explicit JS hook function name for formatting search failures (falls back to `"formatSearchFailure"` by convention if omitted).
    public let failureMessageFunction: String?
    /// Optional static user-facing messages for search failure / empty / verification states.
    public let messages: SourceSearchMessagesConfig

    public init(
        supportsNativeSearch: Bool,
        requiresCookieVerification: Bool = false,
        userAgent: String? = nil,
        request: SourceRequestTemplate,
        cookieVerification: SourceCookieVerificationConfig? = nil,
        skipInitialFetch: Bool = false,
        function: String = "parseSearch",
        failureMessageFunction: String? = nil,
        messages: SourceSearchMessagesConfig = SourceSearchMessagesConfig()
    ) {
        self.supportsNativeSearch = supportsNativeSearch
        self.requiresCookieVerification = requiresCookieVerification
        self.userAgent = userAgent
        self.request = request
        self.cookieVerification = cookieVerification
        self.skipInitialFetch = skipInitialFetch
        self.function = function
        self.failureMessageFunction = failureMessageFunction
        self.messages = messages
    }
}

/// Feature 2 configuration: Episode list parsing (`features.episodes`, optional; defaults to in-app WebView fallback when omitted).
public struct SourceEpisodesFeatureConfig: Equatable, Sendable {
    public let supportsNativeEpisodes: Bool
    public let userAgent: String?
    public let headers: [String: String]
    public let encoding: String?
    public let skipInitialFetch: Bool
    public let function: String

    public init(
        supportsNativeEpisodes: Bool,
        userAgent: String? = nil,
        headers: [String: String] = [:],
        encoding: String? = nil,
        skipInitialFetch: Bool = false,
        function: String = "parseEpisodes"
    ) {
        self.supportsNativeEpisodes = supportsNativeEpisodes
        self.userAgent = userAgent
        self.headers = headers
        self.encoding = encoding
        self.skipInitialFetch = skipInitialFetch
        self.function = function
    }
}

/// Feature 3 configuration: Native video URL parsing (`features.video`, optional; defaults to in-app WebView fallback when omitted).
public struct SourceVideoFeatureConfig: Equatable, Sendable {
    public let supportsNativeVideo: Bool
    public let userAgent: String?
    public let headers: [String: String]
    public let encoding: String?
    public let skipInitialFetch: Bool
    public let function: String

    public init(
        supportsNativeVideo: Bool,
        userAgent: String? = nil,
        headers: [String: String] = [:],
        encoding: String? = nil,
        skipInitialFetch: Bool = false,
        function: String = "parseVideo"
    ) {
        self.supportsNativeVideo = supportsNativeVideo
        self.userAgent = userAgent
        self.headers = headers
        self.encoding = encoding
        self.skipInitialFetch = skipInitialFetch
        self.function = function
    }
}

/// Extensible custom feature configuration declared under `features.<customKey>`.
public struct SourceExtensionFeatureConfig: Equatable, Sendable {
    public let name: String
    public let function: String
    public let userAgent: String?
    public let options: [String: SourceValue]

    public init(
        name: String,
        function: String,
        userAgent: String? = nil,
        options: [String: SourceValue] = [:]
    ) {
        self.name = name
        self.function = function
        self.userAgent = userAgent
        self.options = options
    }
}

/// Container of all declared capabilities under `features`.
public struct SourceFeaturesConfig: Equatable, Sendable {
    public let search: SourceSearchFeatureConfig
    public let episodes: SourceEpisodesFeatureConfig?
    public let video: SourceVideoFeatureConfig?
    public let extensions: [String: SourceExtensionFeatureConfig]

    public init(
        search: SourceSearchFeatureConfig,
        episodes: SourceEpisodesFeatureConfig? = nil,
        video: SourceVideoFeatureConfig? = nil,
        extensions: [String: SourceExtensionFeatureConfig] = [:]
    ) {
        self.search = search
        self.episodes = episodes
        self.video = video
        self.extensions = extensions
    }
}

/// Validated metadata and feature specification parsed from `manifest.yaml` / `manifest.yml`.
public struct SourceManifest: Equatable, Sendable {
    // MARK: - Basic Properties
    public let name: String
    public let icon: String?
    public let packageName: String
    public let versionName: String
    public let versionCode: Int
    public let compatibleParserVersion: String
    public let parserVersionRange: SourceVersionRange
    public let description: String
    public let developer: String
    public let signature: SourceSignatureInfo?
    public let updateURL: URL?
    public let developerURL: URL?
    public let homepageURL: URL?

    // MARK: - Runtime & Extensibility
    public let scriptPath: String
    public let userAgent: String?
    public let webView: SourceWebViewConfig
    public let extra: [String: SourceValue]
    public let features: SourceFeaturesConfig

    /// Raw parsed YAML dictionary preserved for script inspection (`env.manifest`).
    public let rawRepresentation: [String: SourceValue]

    /// Whether any configured feature requires loading and executing JavaScript code.
    public var requiresJavaScriptRuntime: Bool {
        if features.search.supportsNativeSearch
            || features.search.requiresCookieVerification
            || features.search.failureMessageFunction != nil {
            return true
        }
        if features.episodes?.supportsNativeEpisodes == true {
            return true
        }
        if features.video?.supportsNativeVideo == true {
            return true
        }
        if !features.extensions.isEmpty {
            return true
        }
        return false
    }

    public init(
        name: String,
        icon: String?,
        packageName: String,
        versionName: String,
        versionCode: Int,
        compatibleParserVersion: String,
        parserVersionRange: SourceVersionRange,
        description: String,
        developer: String,
        signature: SourceSignatureInfo?,
        updateURL: URL?,
        developerURL: URL?,
        homepageURL: URL?,
        scriptPath: String = "script.js",
        userAgent: String? = nil,
        webView: SourceWebViewConfig = SourceWebViewConfig(),
        extra: [String: SourceValue] = [:],
        features: SourceFeaturesConfig,
        rawRepresentation: [String: SourceValue] = [:]
    ) {
        self.name = name
        self.icon = icon
        self.packageName = packageName
        self.versionName = versionName
        self.versionCode = versionCode
        self.compatibleParserVersion = compatibleParserVersion
        self.parserVersionRange = parserVersionRange
        self.description = description
        self.developer = developer
        self.signature = signature
        self.updateURL = updateURL
        self.developerURL = developerURL
        self.homepageURL = homepageURL
        self.scriptPath = scriptPath
        self.userAgent = userAgent
        self.webView = webView
        self.extra = extra
        self.features = features
        self.rawRepresentation = rawRepresentation
    }

    // MARK: - Parsing & Validation

    /// Parses and validates a `SourceManifest` from raw YAML text.
    public static func parse(yamlText: String) throws -> SourceManifest {
        let rootValue = try SourceYAMLParser.parse(yamlText)
        return try decode(from: rootValue)
    }

    /// Decodes and validates a `SourceManifest` from a parsed `SourceValue`.
    public static func decode(from value: SourceValue) throws -> SourceManifest {
        guard let root = value.objectValue else {
            throw SourceParserError.invalidManifest("Root YAML node must be a mapping.")
        }

        let name = try requireNonEmptyString("name", in: root)
        let icon = optionalNonEmptyString("icon", in: root)

        let packageName = try requireNonEmptyString("packageName", in: root)
        guard isValidPackageName(packageName) else {
            throw SourceParserError.invalidManifest(
                "Invalid 'packageName' ('\(packageName)'). Expected reverse-DNS identifier such as 'com.example.source'."
            )
        }

        let versionName = try requireCoercedString("versionName", in: root)
        guard let versionCode = root["versionCode"]?.intValue, versionCode >= 1 else {
            throw SourceParserError.invalidManifest("'versionCode' must be an integer >= 1.")
        }

        let compatibleParserVersion = try requireCoercedString("compatibleParserVersion", in: root)
        guard let parserVersionRange = SourceVersionRange(parsing: compatibleParserVersion) else {
            throw SourceParserError.invalidManifest(
                "Invalid 'compatibleParserVersion' SemVer range: '\(compatibleParserVersion)'."
            )
        }

        let description = root["description"]?.coercedStringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let developer = try requireNonEmptyString("developer", in: root)
        let signature = try parseSignature(root["signature"])

        let updateURL = try parseOptionalHTTPURL("updateUrl", in: root)
        let developerURL = try parseOptionalHTTPURL("developerUrl", in: root)
        let homepageURL = try parseOptionalHTTPURL("homepageUrl", in: root)

        let scriptPath = optionalNonEmptyString("script", in: root) ?? "script.js"
        let userAgent = optionalNonEmptyString("userAgent", in: root)
        let webView = try parseWebViewConfig(root["webView"], entryScriptPath: scriptPath)

        guard let featuresDict = root["features"]?.objectValue else {
            throw SourceParserError.invalidManifest("Missing required 'features' mapping.")
        }
        let features = try parseFeatures(featuresDict)

        let knownRootKeys: Set<String> = [
            "name", "icon", "packageName", "versionName", "versionCode",
            "compatibleParserVersion", "description", "developer", "signature",
            "updateUrl", "developerUrl", "homepageUrl", "script", "userAgent",
            "webView", "extra", "features",
        ]
        var extra: [String: SourceValue] = root["extra"]?.objectValue ?? [:]
        for (key, val) in root where !knownRootKeys.contains(key) {
            extra[key] = val
        }

        return SourceManifest(
            name: name,
            icon: icon,
            packageName: packageName,
            versionName: versionName,
            versionCode: versionCode,
            compatibleParserVersion: compatibleParserVersion,
            parserVersionRange: parserVersionRange,
            description: description,
            developer: developer,
            signature: signature,
            updateURL: updateURL,
            developerURL: developerURL,
            homepageURL: homepageURL,
            scriptPath: scriptPath,
            userAgent: userAgent,
            webView: webView,
            extra: extra,
            features: features,
            rawRepresentation: root
        )
    }

    // MARK: - Feature parsing

    private static func parseFeatures(_ dict: [String: SourceValue]) throws -> SourceFeaturesConfig {
        guard let searchObj = dict["search"]?.objectValue else {
            throw SourceParserError.invalidManifest("Missing required 'features.search' configuration.")
        }
        let search = try parseSearchFeature(searchObj)

        let episodes: SourceEpisodesFeatureConfig?
        if let episodesVal = dict["episodes"], !episodesVal.isNull {
            guard let episodesObj = episodesVal.objectValue else {
                throw SourceParserError.invalidManifest("'features.episodes' must be a mapping.")
            }
            episodes = try parseEpisodesFeature(episodesObj)
        } else {
            episodes = nil
        }

        let video: SourceVideoFeatureConfig?
        if let videoVal = dict["video"], !videoVal.isNull {
            guard let videoObj = videoVal.objectValue else {
                throw SourceParserError.invalidManifest("'features.video' must be a mapping.")
            }
            video = try parseVideoFeature(videoObj)
        } else {
            video = nil
        }

        var extensions: [String: SourceExtensionFeatureConfig] = [:]
        for (key, value) in dict where key != "search" && key != "episodes" && key != "video" {
            guard let extObj = value.objectValue else { continue }
            let fn = optionalNonEmptyString("function", in: extObj) ?? key
            let ua = optionalNonEmptyString("userAgent", in: extObj)
            extensions[key] = SourceExtensionFeatureConfig(
                name: key,
                function: fn,
                userAgent: ua,
                options: extObj
            )
        }

        return SourceFeaturesConfig(
            search: search,
            episodes: episodes,
            video: video,
            extensions: extensions
        )
    }

    private static func parseSearchFeature(_ dict: [String: SourceValue]) throws -> SourceSearchFeatureConfig {
        let supportsNativeSearch = try parseOptionalBoolean(
            "supportsNativeSearch",
            in: dict,
            defaultValue: false,
            fieldPath: "features.search.supportsNativeSearch"
        )
        let requiresCookieVerification = try parseOptionalBoolean(
            "requiresCookieVerification",
            in: dict,
            defaultValue: false,
            fieldPath: "features.search.requiresCookieVerification"
        )
        if requiresCookieVerification && !supportsNativeSearch {
            throw SourceParserError.invalidManifest(
                "'features.search.requiresCookieVerification' can only be enabled when 'supportsNativeSearch' is true."
            )
        }

        guard let requestObj = dict["request"]?.objectValue else {
            throw SourceParserError.invalidManifest(
                "Missing required 'features.search.request' configuration."
            )
        }
        let request = try parseRequestTemplate(requestObj, path: "features.search.request")

        var cookieConfig: SourceCookieVerificationConfig?
        if let cookieVal = dict["cookieVerification"], !cookieVal.isNull {
            guard let cookieObj = cookieVal.objectValue else {
                throw SourceParserError.invalidManifest("'features.search.cookieVerification' must be a mapping.")
            }
            guard let verifyURL = try parseOptionalHTTPURL("url", in: cookieObj) else {
                throw SourceParserError.invalidManifest(
                    "Missing valid 'features.search.cookieVerification.url'."
                )
            }
            let checkFn = optionalNonEmptyString("checkFunction", in: cookieObj) ?? "verifyCookie"
            cookieConfig = SourceCookieVerificationConfig(url: verifyURL, checkFunction: checkFn)
        }

        if requiresCookieVerification && cookieConfig == nil {
            throw SourceParserError.invalidManifest(
                "'features.search.cookieVerification' (with 'url') is required when 'requiresCookieVerification' is true."
            )
        }

        let userAgent = optionalNonEmptyString("userAgent", in: dict)
        let skipInitialFetch = dict["skipInitialFetch"]?.boolValue ?? false
        let function = optionalNonEmptyString("function", in: dict) ?? "parseSearch"
        let failureMessageFunction = optionalNonEmptyString("failureMessageFunction", in: dict)
        let messages = try parseSearchMessages(dict["messages"])

        return SourceSearchFeatureConfig(
            supportsNativeSearch: supportsNativeSearch,
            requiresCookieVerification: requiresCookieVerification,
            userAgent: userAgent,
            request: request,
            cookieVerification: cookieConfig,
            skipInitialFetch: skipInitialFetch,
            function: function,
            failureMessageFunction: failureMessageFunction,
            messages: messages
        )
    }

    private static func parseSearchMessages(_ value: SourceValue?) throws -> SourceSearchMessagesConfig {
        guard let value, !value.isNull else {
            return SourceSearchMessagesConfig()
        }
        guard let obj = value.objectValue else {
            throw SourceParserError.invalidManifest("'features.search.messages' must be a mapping.")
        }

        func optionalMessage(_ key: String) throws -> String? {
            guard let fieldValue = obj[key], !fieldValue.isNull else {
                return nil
            }
            guard let text = fieldValue.coercedStringValue?.trimmingCharacters(in: .whitespacesAndNewlines) else {
                throw SourceParserError.invalidManifest("'features.search.messages.\(key)' must be a string.")
            }
            return text.isEmpty ? nil : text
        }

        return SourceSearchMessagesConfig(
            empty: try optionalMessage("empty"),
            cookieVerification: try optionalMessage("cookieVerification"),
            cookieVerificationRetry: try optionalMessage("cookieVerificationRetry"),
            error: try optionalMessage("error")
        )
    }

    private static func parseRequestTemplate(
        _ dict: [String: SourceValue],
        path: String
    ) throws -> SourceRequestTemplate {
        let urlTemplate = try requireNonEmptyString("url", in: dict, pathPrefix: path)
        guard urlTemplate.lowercased().hasPrefix("http://") || urlTemplate.lowercased().hasPrefix("https://") else {
            throw SourceParserError.invalidManifest("'\(path).url' must start with http:// or https://.")
        }

        let methodRaw = (optionalNonEmptyString("method", in: dict) ?? "GET").uppercased()
        guard let method = SourceHTTPMethod(rawValue: methodRaw) else {
            throw SourceParserError.invalidManifest("'\(path).method' must be 'GET' or 'POST'.")
        }

        let keywordParam = optionalNonEmptyString("keywordParam", in: dict)
        let bodyTemplate = optionalNonEmptyString("bodyTemplate", in: dict)

        let urlHasPlaceholder = urlTemplate.contains("{keyword}") || urlTemplate.contains("{rawKeyword}")
        let bodyHasPlaceholder = bodyTemplate?.contains("{keyword}") == true || bodyTemplate?.contains("{rawKeyword}") == true
        if keywordParam == nil && !urlHasPlaceholder && !bodyHasPlaceholder {
            throw SourceParserError.invalidManifest(
                "'\(path)' must specify 'keywordParam' or include '{keyword}' in 'url' / 'bodyTemplate'."
            )
        }

        let extraParams = try parseStringDictionary(dict["extraParams"], fieldName: "\(path).extraParams")
        let headers = try parseStringDictionary(dict["headers"], fieldName: "\(path).headers")

        let bodyEncodingRaw = (optionalNonEmptyString("bodyEncoding", in: dict) ?? "form").lowercased()
        guard let bodyEncoding = SourceBodyEncoding(rawValue: bodyEncodingRaw) else {
            throw SourceParserError.invalidManifest(
                "'\(path).bodyEncoding' must be 'form', 'json', or 'raw'."
            )
        }

        let encoding = optionalNonEmptyString("encoding", in: dict)

        return SourceRequestTemplate(
            urlTemplate: urlTemplate,
            method: method,
            keywordParam: keywordParam,
            extraParams: extraParams,
            bodyEncoding: bodyEncoding,
            bodyTemplate: bodyTemplate,
            headers: headers,
            encoding: encoding
        )
    }

    private static func parseEpisodesFeature(_ dict: [String: SourceValue]) throws -> SourceEpisodesFeatureConfig {
        let supportsNative = try parseOptionalBoolean(
            "supportsNativeEpisodes",
            in: dict,
            defaultValue: false,
            fieldPath: "features.episodes.supportsNativeEpisodes"
        )
        let userAgent = optionalNonEmptyString("userAgent", in: dict)
        let headers = try parseStringDictionary(dict["headers"], fieldName: "features.episodes.headers")
        let encoding = optionalNonEmptyString("encoding", in: dict)
        let skipInitialFetch = dict["skipInitialFetch"]?.boolValue ?? false
        let function = optionalNonEmptyString("function", in: dict) ?? "parseEpisodes"

        return SourceEpisodesFeatureConfig(
            supportsNativeEpisodes: supportsNative,
            userAgent: userAgent,
            headers: headers,
            encoding: encoding,
            skipInitialFetch: skipInitialFetch,
            function: function
        )
    }

    private static func parseVideoFeature(_ dict: [String: SourceValue]) throws -> SourceVideoFeatureConfig {
        let supportsNative = try parseOptionalBoolean(
            "supportsNativeVideo",
            in: dict,
            defaultValue: false,
            fieldPath: "features.video.supportsNativeVideo"
        )
        let userAgent = optionalNonEmptyString("userAgent", in: dict)
        let headers = try parseStringDictionary(dict["headers"], fieldName: "features.video.headers")
        let encoding = optionalNonEmptyString("encoding", in: dict)
        let skipInitialFetch = dict["skipInitialFetch"]?.boolValue ?? false
        let function = optionalNonEmptyString("function", in: dict) ?? "parseVideo"

        return SourceVideoFeatureConfig(
            supportsNativeVideo: supportsNative,
            userAgent: userAgent,
            headers: headers,
            encoding: encoding,
            skipInitialFetch: skipInitialFetch,
            function: function
        )
    }

    private static func parseWebViewConfig(
        _ value: SourceValue?,
        entryScriptPath: String
    ) throws -> SourceWebViewConfig {
        guard let value, !value.isNull else {
            return SourceWebViewConfig()
        }
        guard let dict = value.objectValue else {
            throw SourceParserError.invalidManifest("'webView' must be a mapping.")
        }
        guard let scriptsVal = dict["scripts"], !scriptsVal.isNull else {
            return SourceWebViewConfig()
        }
        guard let scriptsArray = scriptsVal.arrayValue else {
            throw SourceParserError.invalidManifest("'webView.scripts' must be a list of '.js' script entries.")
        }

        let resolvedEntryPath = try? SourceZipArchive.resolveRelativePath(entryScriptPath)
        var configs: [SourceWebViewUserScriptConfig] = []
        configs.reserveCapacity(scriptsArray.count)

        for (index, item) in scriptsArray.enumerated() {
            let itemPrefix = "webView.scripts[\(index)]"
            if let rawPath = item.stringValue {
                let normalizedPath = try validateWebViewScriptPath(
                    rawPath,
                    fieldPath: itemPrefix,
                    reservedEntryPath: resolvedEntryPath,
                    rawEntryPath: entryScriptPath
                )
                configs.append(SourceWebViewUserScriptConfig(path: normalizedPath))
            } else if let obj = item.objectValue {
                if obj["code"] != nil || obj["inline"] != nil || obj["source"] != nil {
                    throw SourceParserError.invalidManifest(
                        "'\(itemPrefix)' cannot embed inline JavaScript; place script logic in a separate '.js' file and reference it via 'path'."
                    )
                }
                let rawPath = try requireNonEmptyString("path", in: obj, pathPrefix: itemPrefix)
                let normalizedPath = try validateWebViewScriptPath(
                    rawPath,
                    fieldPath: "\(itemPrefix).path",
                    reservedEntryPath: resolvedEntryPath,
                    rawEntryPath: entryScriptPath
                )

                let injectionTime: SourceWebViewScriptInjectionTime
                if let rawTime = optionalNonEmptyString("injectionTime", in: obj) {
                    guard let parsedTime = SourceWebViewScriptInjectionTime(rawValue: rawTime) else {
                        throw SourceParserError.invalidManifest(
                            "'\(itemPrefix).injectionTime' must be 'documentStart' or 'documentEnd'."
                        )
                    }
                    injectionTime = parsedTime
                } else {
                    injectionTime = .documentEnd
                }

                let forMainFrameOnly = try parseOptionalBoolean(
                    "forMainFrameOnly",
                    in: obj,
                    defaultValue: true,
                    fieldPath: "\(itemPrefix).forMainFrameOnly"
                )

                var stages: Set<SourceWebViewFallbackStage>?
                if let stagesVal = obj["stages"], !stagesVal.isNull {
                    guard let stageArray = stagesVal.arrayValue, !stageArray.isEmpty else {
                        throw SourceParserError.invalidManifest(
                            "'\(itemPrefix).stages' must be a non-empty list of stages ('search', 'episodes', 'video')."
                        )
                    }
                    var parsedStages = Set<SourceWebViewFallbackStage>()
                    for rawStageVal in stageArray {
                        guard let rawStage = rawStageVal.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                              let stage = SourceWebViewFallbackStage(rawValue: rawStage) else {
                            throw SourceParserError.invalidManifest(
                                "'\(itemPrefix).stages' contains an invalid stage; expected 'search', 'episodes', or 'video'."
                            )
                        }
                        parsedStages.insert(stage)
                    }
                    stages = parsedStages
                }

                let matchPatterns = try parseURLPatternList(
                    obj["match"] ?? obj["matchUrls"],
                    fieldPath: "\(itemPrefix).match"
                )
                let excludePatterns = try parseURLPatternList(
                    obj["exclude"] ?? obj["excludeUrls"],
                    fieldPath: "\(itemPrefix).exclude"
                )

                configs.append(
                    SourceWebViewUserScriptConfig(
                        path: normalizedPath,
                        injectionTime: injectionTime,
                        forMainFrameOnly: forMainFrameOnly,
                        stages: stages,
                        matchURLPatterns: matchPatterns,
                        excludeURLPatterns: excludePatterns
                    )
                )
            } else {
                throw SourceParserError.invalidManifest(
                    "'\(itemPrefix)' must be a '.js' file path string or mapping."
                )
            }
        }

        return SourceWebViewConfig(scripts: configs)
    }

    private static func validateWebViewScriptPath(
        _ rawPath: String,
        fieldPath: String,
        reservedEntryPath: String?,
        rawEntryPath: String
    ) throws -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SourceParserError.invalidManifest("'\(fieldPath)' must be a non-empty '.js' file path.")
        }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            throw SourceParserError.invalidManifest(
                "'\(fieldPath)' ('\(trimmed)') must be a local '.js' file inside the ZIP package, not a remote URL."
            )
        }
        let normalized: String
        do {
            normalized = try SourceZipArchive.resolveRelativePath(trimmed)
        } catch {
            throw SourceParserError.invalidManifest(
                "'\(fieldPath)' ('\(trimmed)') is not a valid archive-relative file path."
            )
        }
        guard normalized.lowercased().hasSuffix(".js") else {
            throw SourceParserError.invalidManifest(
                "'\(fieldPath)' ('\(trimmed)') must reference a '.js' file."
            )
        }
        if let reservedEntryPath, normalized == reservedEntryPath {
            throw SourceParserError.invalidManifest(
                "'\(fieldPath)' ('\(trimmed)') must reference a dedicated WebView '.js' file separate from parser entry script '\(rawEntryPath)'."
            )
        }
        return normalized
    }

    private static func parseURLPatternList(
        _ value: SourceValue?,
        fieldPath: String
    ) throws -> [String] {
        guard let value, !value.isNull else { return [] }
        guard let array = value.arrayValue else {
            throw SourceParserError.invalidManifest("'\(fieldPath)' must be a list of URL pattern strings.")
        }
        var patterns: [String] = []
        patterns.reserveCapacity(array.count)
        for (idx, element) in array.enumerated() {
            guard let text = element.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else {
                throw SourceParserError.invalidManifest("'\(fieldPath)[\(idx)]' must be a non-empty string.")
            }
            let regexText = SourceWebViewUserScriptConfig.wildcardPatternToRegex(text)
            guard (try? NSRegularExpression(pattern: regexText, options: [.caseInsensitive])) != nil else {
                throw SourceParserError.invalidManifest("'\(fieldPath)[\(idx)]' ('\(text)') is not a valid URL pattern.")
            }
            patterns.append(text)
        }
        return patterns
    }

    private static func parseOptionalBoolean(
        _ key: String,
        in dict: [String: SourceValue],
        defaultValue: Bool,
        fieldPath: String
    ) throws -> Bool {
        guard let value = dict[key], !value.isNull else {
            return defaultValue
        }
        guard let flag = value.boolValue else {
            throw SourceParserError.invalidManifest("'\(fieldPath)' must be a boolean.")
        }
        return flag
    }

    private static func parseSignature(_ value: SourceValue?) throws -> SourceSignatureInfo? {
        guard let value, !value.isNull else { return nil }
        if let raw = value.coercedStringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            if raw.lowercased().hasPrefix("ed25519:") {
                let remainder = String(raw.dropFirst("ed25519:".count))
                let parts = remainder.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                let pubKey = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !pubKey.isEmpty else {
                    throw SourceParserError.invalidManifest("Ed25519 signature must provide a non-empty public key.")
                }
                let inlineSig = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : nil
                return .ed25519(publicKey: pubKey, signature: (inlineSig?.isEmpty == false) ? inlineSig : nil)
            }
            return .token(raw)
        }

        if let obj = value.objectValue {
            let algorithm = (optionalNonEmptyString("algorithm", in: obj) ?? "token").lowercased()
            if algorithm == "ed25519" {
                let pubKey = try requireNonEmptyString("publicKey", in: obj, pathPrefix: "signature")
                let sig = optionalNonEmptyString("value", in: obj)
                return .ed25519(publicKey: pubKey, signature: sig)
            } else if algorithm == "token" {
                let token = try requireNonEmptyString("value", in: obj, pathPrefix: "signature")
                return .token(token)
            } else {
                throw SourceParserError.invalidManifest("Unsupported signature algorithm: '\(algorithm)'.")
            }
        }

        throw SourceParserError.invalidManifest("'signature' must be a string or mapping.")
    }

    // MARK: - Field validation helpers

    private static func isValidPackageName(_ name: String) -> Bool {
        let pattern = #"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_-]*)+$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(location: 0, length: (name as NSString).length)
        return regex.firstMatch(in: name, range: range) != nil
    }

    private static func requireNonEmptyString(
        _ key: String,
        in dict: [String: SourceValue],
        pathPrefix: String? = nil
    ) throws -> String {
        let label = pathPrefix.map { "\($0).\(key)" } ?? key
        guard let raw = dict[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            throw SourceParserError.invalidManifest("Missing or empty required string field '\(label)'.")
        }
        return raw
    }

    private static func requireCoercedString(
        _ key: String,
        in dict: [String: SourceValue],
        pathPrefix: String? = nil
    ) throws -> String {
        let label = pathPrefix.map { "\($0).\(key)" } ?? key
        guard let raw = dict[key]?.coercedStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            throw SourceParserError.invalidManifest("Missing or empty required field '\(label)'.")
        }
        return raw
    }

    private static func optionalNonEmptyString(_ key: String, in dict: [String: SourceValue]) -> String? {
        guard let raw = dict[key]?.coercedStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private static func parseOptionalHTTPURL(_ key: String, in dict: [String: SourceValue]) throws -> URL? {
        guard let raw = optionalNonEmptyString(key, in: dict) else {
            return nil
        }
        guard let url = SourceURLResolver.resolve(raw, baseURL: nil),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw SourceParserError.invalidManifest("Field '\(key)' must be a valid http(s) URL, got '\(raw)'.")
        }
        return url
    }

    private static func parseStringDictionary(
        _ value: SourceValue?,
        fieldName: String
    ) throws -> [String: String] {
        guard let value, !value.isNull else { return [:] }
        guard let obj = value.objectValue else {
            throw SourceParserError.invalidManifest("'\(fieldName)' must be a string dictionary.")
        }
        var out: [String: String] = [:]
        for (k, v) in obj {
            guard let text = v.coercedStringValue else {
                throw SourceParserError.invalidManifest("'\(fieldName).\(k)' must be a scalar value.")
            }
            out[k] = text
        }
        return out
    }
}
