import Foundation

/// Forgiving URL resolver capable of handling relative paths, protocol-relative URLs (`//...`),
/// and raw Unicode characters found in scraped HTML links.
public enum SourceURLResolver {
    public static func resolve(_ raw: String, baseURL: URL?) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("//") {
            let scheme = baseURL?.scheme ?? "https"
            return resolve("\(scheme):\(trimmed)", baseURL: nil)
        }

        if let direct = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL,
           direct.scheme != nil {
            return direct
        }

        // Percent-encode raw non-ASCII or space characters while preserving existing `%XX` escapes and URL delimiters.
        var allowed = CharacterSet.urlQueryAllowed
        allowed.insert(charactersIn: "#%[]")
        guard let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return nil
        }
        if let resolved = URL(string: encoded, relativeTo: baseURL)?.absoluteURL,
           resolved.scheme != nil {
            return resolved
        }
        return nil
    }
}

/// Complete browser navigation payload when a feature falls back to external/in-app browser opening.
public struct SourceBrowserNavigationAction: Equatable, Sendable {
    public let url: URL
    public let method: SourceHTTPMethod
    public let headers: [String: String]
    public let parameters: [String: String]
    public let body: Data?

    public init(
        url: URL,
        method: SourceHTTPMethod = .get,
        headers: [String: String] = [:],
        parameters: [String: String] = [:],
        body: Data? = nil
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.parameters = parameters
        self.body = body
    }

    /// Builds a `URLRequest` ready for loading in a browser view or `URLSession`.
    public var urlRequest: URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = body
        return request
    }

    /// Generates an auto-submitting HTML `<form>` document for `POST` form requests when jumping to a browser view.
    /// Returns `nil` for `GET` requests.
    public func autoSubmittingHTMLForm() -> String? {
        guard method == .post else { return nil }
        let escapedAction = Self.escapeHTMLAttribute(url.absoluteString)
        let inputs = parameters
            .sorted(by: { $0.key < $1.key })
            .map { key, value in
                let k = Self.escapeHTMLAttribute(key)
                let v = Self.escapeHTMLAttribute(value)
                return "<input type=\"hidden\" name=\"\(k)\" value=\"\(v)\">"
            }
            .joined(separator: "\n")

        return """
        <!doctype html>
        <html>
        <head><meta charset="utf-8"></head>
        <body onload="document.forms[0].submit()">
        <form method="POST" action="\(escapedAction)">
        \(inputs)
        </form>
        </body>
        </html>
        """
    }

    private static func escapeHTMLAttribute(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

extension SourceRequestTemplate {
    /// Materializes a concrete request/navigation descriptor for a search `keyword`.
    public func buildAction(
        keyword: String,
        effectiveUserAgent: String?
    ) throws -> SourceBrowserNavigationAction {
        let encodedKeyword = Self.formURLEncode(keyword)
        var resolvedURLString = urlTemplate
            .replacingOccurrences(of: "{keyword}", with: encodedKeyword)
            .replacingOccurrences(of: "{rawKeyword}", with: keyword)

        let urlAlreadyReplacedKeyword =
            urlTemplate.contains("{keyword}") || urlTemplate.contains("{rawKeyword}")

        var allParameters = extraParams
        if let keywordParam, !urlAlreadyReplacedKeyword {
            allParameters[keywordParam] = keyword
        }

        var finalHeaders = headers
        if let effectiveUserAgent,
           !finalHeaders.keys.contains(where: { $0.caseInsensitiveCompare("User-Agent") == .orderedSame }) {
            finalHeaders["User-Agent"] = effectiveUserAgent
        }

        switch method {
        case .get:
            if !allParameters.isEmpty {
                guard var components = URLComponents(string: resolvedURLString) else {
                    throw SourceParserError.invalidRequestConfiguration("Invalid search URL: '\(resolvedURLString)'.")
                }
                var queryItems = components.queryItems ?? []
                for key in allParameters.keys.sorted() {
                    queryItems.append(URLQueryItem(name: key, value: allParameters[key]))
                }
                components.queryItems = queryItems
                if let built = components.url?.absoluteString {
                    resolvedURLString = built
                }
            }

            guard let finalURL = SourceURLResolver.resolve(resolvedURLString, baseURL: nil) else {
                throw SourceParserError.invalidRequestConfiguration("Invalid resolved GET URL: '\(resolvedURLString)'.")
            }
            return SourceBrowserNavigationAction(
                url: finalURL,
                method: .get,
                headers: finalHeaders,
                parameters: allParameters,
                body: nil
            )

        case .post:
            guard let finalURL = SourceURLResolver.resolve(resolvedURLString, baseURL: nil) else {
                throw SourceParserError.invalidRequestConfiguration("Invalid resolved POST URL: '\(resolvedURLString)'.")
            }

            let bodyData: Data?
            switch bodyEncoding {
            case .form:
                if !finalHeaders.keys.contains(where: { $0.caseInsensitiveCompare("Content-Type") == .orderedSame }) {
                    finalHeaders["Content-Type"] = "application/x-www-form-urlencoded; charset=utf-8"
                }
                let encodedPairs = allParameters
                    .sorted(by: { $0.key < $1.key })
                    .map { "\(Self.formURLEncode($0.key))=\(Self.formURLEncode($0.value))" }
                    .joined(separator: "&")
                bodyData = Data(encodedPairs.utf8)

            case .json:
                if !finalHeaders.keys.contains(where: { $0.caseInsensitiveCompare("Content-Type") == .orderedSame }) {
                    finalHeaders["Content-Type"] = "application/json; charset=utf-8"
                }
                if let bodyTemplate {
                    let jsonEscapedKeyword = Self.escapeJSONStringContent(keyword)
                    let rendered = bodyTemplate
                        .replacingOccurrences(of: "{keyword}", with: jsonEscapedKeyword)
                        .replacingOccurrences(of: "{rawKeyword}", with: keyword)
                    bodyData = Data(rendered.utf8)
                } else {
                    bodyData = try JSONSerialization.data(withJSONObject: allParameters, options: [.sortedKeys])
                }

            case .raw:
                let rendered = (bodyTemplate ?? "")
                    .replacingOccurrences(of: "{keyword}", with: encodedKeyword)
                    .replacingOccurrences(of: "{rawKeyword}", with: keyword)
                bodyData = Data(rendered.utf8)
            }

            return SourceBrowserNavigationAction(
                url: finalURL,
                method: .post,
                headers: finalHeaders,
                parameters: allParameters,
                body: bodyData
            )
        }
    }

    static func formURLEncode(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    private static func escapeJSONStringContent(_ text: String) -> String {
        guard let data = try? JSONEncoder().encode(text),
              let quoted = String(data: data, encoding: .utf8),
              quoted.count >= 2 else {
            return text
        }
        return String(quoted.dropFirst().dropLast())
    }
}

/// Information required by the host UI to present WebView captcha/cookie verification.
public struct SourceCookieChallenge: Equatable, Sendable {
    public let packageName: String
    public let sourceName: String
    public let verificationURL: URL
    public let userAgent: String
    public let reason: String?

    public init(
        packageName: String,
        sourceName: String,
        verificationURL: URL,
        userAgent: String,
        reason: String? = nil
    ) {
        self.packageName = packageName
        self.sourceName = sourceName
        self.verificationURL = verificationURL
        self.userAgent = userAgent
        self.reason = reason
    }
}

// MARK: - Feature 1: Search Models

/// Minimal structured search entry returned by a native search parser.
public struct SourceSearchItem: Codable, Equatable, Sendable {
    public let title: String
    public let detailURL: URL

    public init(title: String, detailURL: URL) {
        self.title = title
        self.detailURL = detailURL
    }
}

/// Result of invoking Feature 1 (`search`).
public enum SourceSearchOutcome: Equatable, Sendable {
    /// Module does not implement native search; load the returned request in the in-app WebView.
    case openInBrowser(SourceBrowserNavigationAction)
    /// Native search requires valid cookies; present a WebView for `SourceCookieChallenge`.
    case requiresCookieVerification(SourceCookieChallenge)
    /// Native search succeeded with parsed entries.
    case results([SourceSearchItem])
    /// Native search reported a module-defined user-facing message (e.g. empty hint or `bgm.failSearch(...)`).
    case failure(reason: SourceSearchFailureReason, message: String)
}

// MARK: - Feature 2: Episode List Models

/// A single episode entry with its title and play page URL.
public struct SourceEpisode: Codable, Equatable, Sendable {
    public let title: String
    public let playPageURL: URL

    public init(title: String, playPageURL: URL) {
        self.title = title
        self.playPageURL = playPageURL
    }
}

/// An optional episode group within a play line (e.g. `"正片"`, `"OVA"`).
/// `name` is `nil` when the site does not group episodes.
public struct SourceEpisodeGroup: Codable, Equatable, Sendable {
    public let name: String?
    public let episodes: [SourceEpisode]

    public init(name: String? = nil, episodes: [SourceEpisode]) {
        self.name = name
        self.episodes = episodes
    }
}

/// An optional play line / route (e.g. `"线路一"`, `"备用线路"`).
/// `name` is `nil` when the site does not distinguish play lines.
public struct SourcePlayLine: Codable, Equatable, Sendable {
    public let name: String?
    public let groups: [SourceEpisodeGroup]

    public init(name: String? = nil, groups: [SourceEpisodeGroup]) {
        self.name = name
        self.groups = groups
    }

    public var allEpisodes: [SourceEpisode] {
        groups.flatMap(\.episodes)
    }
}

/// Structured episode catalog returned by Feature 2 (`episodes`).
public struct SourceEpisodeCatalog: Codable, Equatable, Sendable {
    public let lines: [SourcePlayLine]

    public init(lines: [SourcePlayLine]) {
        self.lines = lines
    }

    /// `true` when at least one play line provides an explicit line name.
    public var hasNamedLines: Bool {
        lines.contains { ($0.name?.isEmpty == false) }
    }

    /// `true` when at least one episode group provides an explicit group name.
    public var hasNamedGroups: Bool {
        lines.contains { line in
            line.groups.contains { ($0.name?.isEmpty == false) }
        }
    }

    /// Flattened list of all episodes across all play lines and groups.
    public var allEpisodes: [SourceEpisode] {
        lines.flatMap(\.allEpisodes)
    }
}

/// Result of invoking Feature 2 (`episodes`).
public enum SourceEpisodesOutcome: Equatable, Sendable {
    /// Module does not implement native episode parsing; load `detailURL` in the in-app WebView.
    case openInBrowser(SourceBrowserNavigationAction)
    /// Site requested cookie verification while loading episode data.
    case requiresCookieVerification(SourceCookieChallenge)
    /// Native episode parsing succeeded.
    case catalog(SourceEpisodeCatalog)
}

// MARK: - Feature 3: Native Video URL Models

/// Resolved playable stream URL (plus optional playback HTTP headers such as `Referer` or `User-Agent`).
public struct SourceVideoStream: Codable, Equatable, Sendable {
    public let url: URL
    public let headers: [String: String]

    public init(url: URL, headers: [String: String] = [:]) {
        self.url = url
        self.headers = headers
    }
}

/// Result of invoking Feature 3 (`video`).
public enum SourceVideoOutcome: Equatable, Sendable {
    /// Module does not implement native video URL extraction; load `playPageURL` in the in-app WebView.
    case openInBrowser(SourceBrowserNavigationAction)
    /// Site requested cookie verification while loading video data.
    case requiresCookieVerification(SourceCookieChallenge)
    /// Native video extraction succeeded with a playable URL.
    case stream(SourceVideoStream)
}

// MARK: - Unpacked Source Package

/// Unpacked, validated representation of a search source `.zip` module.
public struct SourcePackage: Equatable, Sendable {
    public let manifest: SourceManifest
    public let archive: SourceZipArchive
    public let iconData: Data?
    public let remoteIconURL: URL?
    public let entryScriptSource: String?
    public let webViewUserScripts: [SourceWebViewUserScript]

    public init(
        manifest: SourceManifest,
        archive: SourceZipArchive,
        iconData: Data?,
        remoteIconURL: URL?,
        entryScriptSource: String?,
        webViewUserScripts: [SourceWebViewUserScript] = []
    ) {
        self.manifest = manifest
        self.archive = archive
        self.iconData = iconData
        self.remoteIconURL = remoteIconURL
        self.entryScriptSource = entryScriptSource
        self.webViewUserScripts = webViewUserScripts
    }

    /// Returns all packaged WebView user scripts configured for the given fallback `stage`,
    /// preserving their declaration order in `manifest.yaml`.
    public func webViewScripts(for stage: SourceWebViewFallbackStage) -> [SourceWebViewUserScript] {
        webViewUserScripts.filter { $0.config.applies(to: stage) }
    }

    /// Unpacks, validates, checks parser version compatibility, and optionally verifies cryptographic signatures
    /// for a search source `.zip` archive in memory.
    public static func load(
        fromZipData data: Data,
        currentParserVersion: SourceSemanticVersion = BgmSourceParser.semanticVersion,
        validateCompatibility: Bool = true,
        verifyCryptographicSignature: Bool = true,
        limits: SourceZipExtractionLimits = .standard
    ) throws -> SourcePackage {
        let archive = try SourceZipArchive(data: data, limits: limits)
        guard let manifestText = String(data: archive.manifestData, encoding: .utf8) else {
            throw SourceParserError.invalidManifest("Manifest file is not valid UTF-8.")
        }
        let manifest = try SourceManifest.parse(yamlText: manifestText)

        if validateCompatibility && !manifest.parserVersionRange.contains(currentParserVersion) {
            throw SourceParserError.incompatibleParserVersion(
                requiredRange: manifest.compatibleParserVersion,
                currentVersion: currentParserVersion.description
            )
        }

        // Resolve icon (either packaged file inside ZIP or external http(s) URL).
        var iconData: Data?
        var remoteIconURL: URL?
        if let iconSpec = manifest.icon {
            if iconSpec.lowercased().hasPrefix("http://") || iconSpec.lowercased().hasPrefix("https://") {
                remoteIconURL = SourceURLResolver.resolve(iconSpec, baseURL: nil)
            } else {
                guard let bytes = try archive.data(forRelativePath: iconSpec) else {
                    throw SourceParserError.invalidManifest(
                        "Icon file '\(iconSpec)' declared in manifest was not found in ZIP archive."
                    )
                }
                iconData = bytes
            }
        }

        // Load entry JavaScript file if any native/JS feature is enabled (or if the script file exists).
        let entryScriptSource: String?
        if let scriptText = try archive.utf8String(forRelativePath: manifest.scriptPath) {
            entryScriptSource = scriptText
        } else if manifest.requiresJavaScriptRuntime {
            throw SourceParserError.missingScriptFile(manifest.scriptPath)
        } else {
            entryScriptSource = nil
        }

        // Load dedicated WebView user scripts declared in `manifest.webView.scripts`.
        var webViewUserScripts: [SourceWebViewUserScript] = []
        webViewUserScripts.reserveCapacity(manifest.webView.scripts.count)
        for scriptConfig in manifest.webView.scripts {
            guard let scriptSource = try archive.utf8String(forRelativePath: scriptConfig.path) else {
                throw SourceParserError.missingScriptFile(scriptConfig.path)
            }
            webViewUserScripts.append(
                SourceWebViewUserScript(
                    packageName: manifest.packageName,
                    config: scriptConfig,
                    source: scriptSource
                )
            )
        }

        let package = SourcePackage(
            manifest: manifest,
            archive: archive,
            iconData: iconData,
            remoteIconURL: remoteIconURL,
            entryScriptSource: entryScriptSource,
            webViewUserScripts: webViewUserScripts
        )

        if verifyCryptographicSignature {
            try SourceSignatureVerifier.verifyPackageIntegrity(package)
        }

        return package
    }

    /// Unpacks and validates a search source `.zip` file at `fileURL`.
    public static func load(
        fromZipURL fileURL: URL,
        currentParserVersion: SourceSemanticVersion = BgmSourceParser.semanticVersion,
        validateCompatibility: Bool = true,
        verifyCryptographicSignature: Bool = true,
        limits: SourceZipExtractionLimits = .standard
    ) throws -> SourcePackage {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw SourceParserError.invalidZipArchive(error.localizedDescription)
        }
        return try load(
            fromZipData: data,
            currentParserVersion: currentParserVersion,
            validateCompatibility: validateCompatibility,
            verifyCryptographicSignature: verifyCryptographicSignature,
            limits: limits
        )
    }
}
