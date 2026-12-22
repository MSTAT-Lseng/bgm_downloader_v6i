// BgmURLRewrite
// Pure URL rewrite matching engine.

import Foundation

/// Matches an input URL against an ordered list of rewrite rules.
public enum URLRewriteEngine {
    /// Returns the rewritten URL and the matched rule, or `(url, nil)` when no rule hits.
    ///
    /// - Rules are evaluated in order; the first matching rule wins.
    /// - Rules with an empty (whitespace-trimmed) replacement URL are skipped.
    /// - Only the first regex match in `url.absoluteString` is replaced; `$1`-style
    ///   capture group references are supported.
    /// - If a rule matches but produces an invalid or schemeless URL, a warning is logged
    ///   and the original URL is returned as a hit (matching stops).
    public static func rewrite(
        _ url: URL,
        rules: [URLRewriteRule],
        regex: (String) -> NSRegularExpression?
    ) -> (url: URL, rule: URLRewriteRule?) {
        let source = url.absoluteString
        let fullRange = NSRange(source.startIndex..., in: source)

        for rule in rules {
            let replacement = rule.replacementURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !replacement.isEmpty else { continue }
            guard let expression = regex(rule.originalURLPattern) else { continue }
            guard let match = expression.firstMatch(in: source, range: fullRange) else { continue }

            let expanded = expression.replacementString(
                for: match,
                in: source,
                offset: 0,
                template: replacement
            )
            let nsSource = source as NSString
            let candidateString = nsSource.replacingCharacters(in: match.range, with: expanded)

            guard let candidateURL = URL(string: candidateString),
                  let scheme = candidateURL.scheme,
                  !scheme.isEmpty else {
                BgmURLRewrite.logger.w(
                    "Rule '\(rule.name)' produced invalid URL '\(candidateString)' from '\(source)'"
                )
                return (url, rule)
            }
            return (candidateURL, rule)
        }

        return (url, nil)
    }
}
