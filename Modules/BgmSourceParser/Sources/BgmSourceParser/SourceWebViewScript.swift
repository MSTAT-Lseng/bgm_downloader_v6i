import Foundation

/// Fallback workflow stage when a search source module loads a page in the in-app WebView.
public enum SourceWebViewFallbackStage: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case search
    case episodes
    case video
}

/// Document lifecycle timing for injecting a WebView user script.
public enum SourceWebViewScriptInjectionTime: String, Codable, Equatable, Sendable {
    /// Injects immediately after the document element is created, before other page assets finish loading.
    case documentStart
    /// Injects after the DOM document finishes loading.
    case documentEnd
}

/// Declarative specification for a standalone JavaScript file packaged inside a `.zip` module
/// to be injected when the module falls back to the in-app WebView (e.g. ad-blocking or page beautification).
public struct SourceWebViewUserScriptConfig: Equatable, Sendable {
    /// Normalized relative path to the `.js` file inside the module `.zip` archive (e.g. `"webview/adblock.js"`).
    public let path: String
    /// Document lifecycle timing for script injection (defaults to `.documentEnd`).
    public let injectionTime: SourceWebViewScriptInjectionTime
    /// When `true` (default), injects only into the main frame; when `false`, injects into all frames including `<iframe>`s.
    public let forMainFrameOnly: Bool
    /// Optional set of fallback stages where this script is active (`nil` means active across all fallback stages).
    public let stages: Set<SourceWebViewFallbackStage>?
    /// Optional wildcard URL patterns (`*` and `*://*.domain/*`). Empty means all URLs match.
    public let matchURLPatterns: [String]
    /// Optional wildcard URL exclusion patterns. Any matching URL skips executing this script.
    public let excludeURLPatterns: [String]

    public init(
        path: String,
        injectionTime: SourceWebViewScriptInjectionTime = .documentEnd,
        forMainFrameOnly: Bool = true,
        stages: Set<SourceWebViewFallbackStage>? = nil,
        matchURLPatterns: [String] = [],
        excludeURLPatterns: [String] = []
    ) {
        self.path = path
        self.injectionTime = injectionTime
        self.forMainFrameOnly = forMainFrameOnly
        self.stages = stages
        self.matchURLPatterns = matchURLPatterns
        self.excludeURLPatterns = excludeURLPatterns
    }

    /// Returns whether this script is enabled for the given WebView fallback `stage`.
    public func applies(to stage: SourceWebViewFallbackStage) -> Bool {
        guard let stages else { return true }
        return stages.contains(stage)
    }

    /// Evaluates `excludeURLPatterns` and `matchURLPatterns` against `url`.
    public func matches(url: URL) -> Bool {
        matches(urlString: url.absoluteString)
    }

    /// Evaluates `excludeURLPatterns` and `matchURLPatterns` against `urlString`.
    public func matches(urlString: String) -> Bool {
        for pattern in excludeURLPatterns {
            if Self.matchesWildcardPattern(pattern, urlString: urlString) {
                return false
            }
        }
        guard !matchURLPatterns.isEmpty else {
            return true
        }
        return matchURLPatterns.contains { Self.matchesWildcardPattern($0, urlString: urlString) }
    }

    /// Converts a URL wildcard pattern (`*` and `://*.`) into an anchored regular expression pattern string.
    ///
    /// - `*` matches any character sequence (`.*`).
    /// - `://*.` matches both the bare domain and any subdomain (`://(?:[^/]+\.)?`).
    /// - Other regex metacharacters (including `?` in query strings) are escaped as literals.
    public static func wildcardPatternToRegex(_ pattern: String) -> String {
        var regex = "^"
        let chars = Array(pattern)
        var index = 0
        let regexMetacharacters: Set<Character> = [
            ".", "+", "?", "^", "$", "{", "}", "(", ")", "|", "[", "]", "\\",
        ]

        while index < chars.count {
            if index + 4 < chars.count,
               chars[index] == ":",
               chars[index + 1] == "/",
               chars[index + 2] == "/",
               chars[index + 3] == "*",
               chars[index + 4] == "." {
                regex += "://(?:[^/]+\\.)?"
                index += 5
                continue
            }

            let ch = chars[index]
            if ch == "*" {
                regex += ".*"
            } else if regexMetacharacters.contains(ch) {
                regex.append("\\")
                regex.append(ch)
            } else {
                regex.append(ch)
            }
            index += 1
        }

        regex += "$"
        return regex
    }

    private static func matchesWildcardPattern(_ pattern: String, urlString: String) -> Bool {
        let regexPattern = wildcardPatternToRegex(pattern)
        guard let regex = try? NSRegularExpression(pattern: regexPattern, options: [.caseInsensitive]) else {
            return false
        }
        let range = NSRange(location: 0, length: (urlString as NSString).length)
        return regex.firstMatch(in: urlString, options: [], range: range) != nil
    }
}

/// Top-level `webView` configuration declared in `manifest.yaml`.
public struct SourceWebViewConfig: Equatable, Sendable {
    public let scripts: [SourceWebViewUserScriptConfig]

    public init(scripts: [SourceWebViewUserScriptConfig] = []) {
        self.scripts = scripts
    }

    public var isEmpty: Bool {
        scripts.isEmpty
    }
}

/// Validated, unpacked WebView user script loaded from a `.zip` search source package.
public struct SourceWebViewUserScript: Equatable, Sendable {
    public let packageName: String
    public let config: SourceWebViewUserScriptConfig
    public let source: String

    public init(
        packageName: String,
        config: SourceWebViewUserScriptConfig,
        source: String
    ) {
        self.packageName = packageName
        self.config = config
        self.source = source
    }

    /// Wraps `source` in an isolated IIFE so multiple `.js` files do not collide in global lexical scope,
    /// and enforces `matchURLPatterns` / `excludeURLPatterns` dynamically against `window.location.href`.
    public func executableSource() -> String {
        let sourceTag = "//# sourceURL=bgm-webview://\(packageName)/\(config.path)"
        if config.matchURLPatterns.isEmpty && config.excludeURLPatterns.isEmpty {
            return """
            (function() {
            \(source)
            })();
            \(sourceTag)
            """
        }

        let excludeRegexes = config.excludeURLPatterns.map(SourceWebViewUserScriptConfig.wildcardPatternToRegex)
        let matchRegexes = config.matchURLPatterns.map(SourceWebViewUserScriptConfig.wildcardPatternToRegex)
        let excludeJSON = Self.encodeJSONStringArray(excludeRegexes)
        let matchJSON = Self.encodeJSONStringArray(matchRegexes)

        return """
        (function() {
        try {
          var __bgmHref = String((typeof window !== "undefined" && window.location && window.location.href) || "");
          var __bgmExclude = \(excludeJSON);
          for (var __i = 0; __i < __bgmExclude.length; __i++) {
            if (new RegExp(__bgmExclude[__i], "i").test(__bgmHref)) return;
          }
          var __bgmMatch = \(matchJSON);
          if (__bgmMatch.length > 0) {
            var __bgmMatched = false;
            for (var __j = 0; __j < __bgmMatch.length; __j++) {
              if (new RegExp(__bgmMatch[__j], "i").test(__bgmHref)) {
                __bgmMatched = true;
                break;
              }
            }
            if (!__bgmMatched) return;
          }
        } catch (_) {}
        (function() {
        \(source)
        })();
        })();
        \(sourceTag)
        """
    }

    private static func encodeJSONStringArray(_ values: [String]) -> String {
        guard let data = try? JSONEncoder().encode(values),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }
}
