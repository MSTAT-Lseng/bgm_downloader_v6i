// BgmComments
// Bangumi short comments (吐槽) module: data layer for scraping subject comments.

import BgmLogger
import Foundation

public enum BgmComments {
    /// Current module version, used to build the User-Agent.
    public static let version = "1.0"

    static let logger = BgmLogger.module("BgmComments")
}
