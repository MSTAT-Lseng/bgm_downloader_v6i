// BgmSubjectDetail
// Bangumi subject detail module: data layer and UI for GET /v0/subjects/{subject_id}.

import BgmLogger
import Foundation

public enum BgmSubjectDetail {
    /// Current module version, used to build the User-Agent.
    public static let version = "1.0"

    static let logger = BgmLogger.module("BgmSubjectDetail")
}
