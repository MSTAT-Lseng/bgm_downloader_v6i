// BgmImportExport
// Import/export of the user's favorites and installed search source modules.

import BgmLogger
import Foundation

/// Namespace and version marker for the import/export module.
public enum BgmImportExport {
    /// Current module version, recorded in exported archives.
    public static let version = "1.0.0"

    static let logger = BgmLogger.module("BgmImportExport")
}
