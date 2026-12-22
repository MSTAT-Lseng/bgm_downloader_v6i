// BgmCore
// Generic URL rewrite hook installed by the App target.

import Foundation

/// Converts an outgoing URL into a rewritten URL without performing any network request.
public protocol URLRewriting: AnyObject, Sendable {
    func rewrittenURL(for url: URL) -> URL
}

/// Process-wide hook for rewriting outgoing non-WebView URLs.
public enum URLRewriteCenter {
    private static let lock = NSLock()
    private static var rewriter: URLRewriting?

    /// Installs or clears the active URL rewriter.
    public static func install(_ rewriter: URLRewriting?) {
        lock.lock()
        self.rewriter = rewriter
        lock.unlock()
    }

    /// Returns the rewritten URL from the installed rewriter, or `url` unchanged if none is installed.
    public static func rewrite(_ url: URL) -> URL {
        lock.lock()
        let current = rewriter
        lock.unlock()
        return current?.rewrittenURL(for: url) ?? url
    }
}
