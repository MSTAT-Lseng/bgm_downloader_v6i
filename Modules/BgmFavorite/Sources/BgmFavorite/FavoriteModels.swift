// BgmFavorite
// Models for locally stored favorite records.

import Foundation

/// Collection state of a favorited subject, using the Bangumi collection categories.
public enum FavoriteStatus: String, Codable, Equatable, Sendable, CaseIterable {
    case wish
    case doing
    case collect
    case onHold = "on_hold"
    case dropped

    /// Chinese label for display.
    public var displayName: String {
        switch self {
        case .wish: return "想看"
        case .doing: return "在看"
        case .collect: return "看过"
        case .onHold: return "搁置"
        case .dropped: return "抛弃"
        }
    }
}

/// A locally stored favorite record.
///
/// Display metadata such as title and cover is intentionally not stored here;
/// consumers can resolve it from `subjectID` when needed.
public struct FavoriteEntry: Codable, Equatable, Sendable, Identifiable {
    /// Bangumi subject ID; used as the stable identity of a favorite.
    public let subjectID: Int
    public var status: FavoriteStatus
    /// User score from 1 through 10, or `nil` when not rated.
    public var rating: Int?
    public var comment: String?
    public let createdAt: Date
    public var updatedAt: Date

    public var id: Int { subjectID }

    private enum CodingKeys: String, CodingKey {
        case subjectID = "subject_id"
        case status
        case rating
        case comment
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(
        subjectID: Int,
        status: FavoriteStatus,
        rating: Int? = nil,
        comment: String? = nil,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.subjectID = subjectID
        self.status = status
        self.rating = rating
        self.comment = comment
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
