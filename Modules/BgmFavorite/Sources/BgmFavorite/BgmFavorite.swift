// BgmFavorite
// Bangumi favorites feature: local persistence and UI for the user's collection.

import BgmLogger
import Foundation

public enum BgmFavorite {
    /// Current module version, used to build the User-Agent for cover image requests.
    public static let version = "1.0"

    static let logger = BgmLogger.module("BgmFavorite")
}
