// BgmURLRewrite
// Built-in URL rewrite rule definitions bundled with the app.

import Foundation

/// Definition of a built-in URL rewrite rule shipped with the app.
public struct URLRewriteBuiltInRule: Sendable, Equatable {
    public let name: String
    public let originalURLPattern: String
    public let replacementURL: String
    public let version: Int

    public init(
        name: String,
        originalURLPattern: String,
        replacementURL: String,
        version: Int
    ) {
        self.name = name
        self.originalURLPattern = originalURLPattern
        self.replacementURL = replacementURL
        self.version = version
    }
}

public enum URLRewriteBuiltInRules {
    public static let all: [URLRewriteBuiltInRule] = [
        URLRewriteBuiltInRule(
            name: "GitHub CDN",
            originalURLPattern: #"^(https://github\.com/.+)$"#,
            replacementURL: "https://gh-proxy.org/$1",
            version: 1
        ),
        URLRewriteBuiltInRule(
            name: "GitHub RAW CDN",
            originalURLPattern: #"^(https://raw.githubusercontent.com/.+)$"#,
            replacementURL: "https://gh-proxy.org/$1",
            version: 1
        ),
        URLRewriteBuiltInRule(
            name: "Bangumi API CDN",
            originalURLPattern: #"^https://api\.bgm\.tv(/.*)?$"#,
            replacementURL: "https://bgmapi.anibt.net$1",
            version: 1
        )
    ]
}
