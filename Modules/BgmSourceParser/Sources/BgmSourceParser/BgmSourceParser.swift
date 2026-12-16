// BgmSourceParser
// Flexible ZIP + YAML + JavaScript search source parser engine.

import BgmLogger
import Foundation

/// Namespace and version metadata for the search source parser engine.
public enum BgmSourceParser {
    /// Current semantic version string of the parser engine.
    public static let version = "1.0.0"

    static let logger = BgmLogger.module("BgmSourceParser")

    /// Parsed semantic version of the parser engine used for module compatibility checks.
    public static let semanticVersion = SourceSemanticVersion(major: 1, minor: 0, patch: 0)

    /// Default HTTP User-Agent used when neither a feature nor the module manifest specifies one.
    public static let defaultUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 15_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.0 Mobile/15E148 Safari/604.1"
}
