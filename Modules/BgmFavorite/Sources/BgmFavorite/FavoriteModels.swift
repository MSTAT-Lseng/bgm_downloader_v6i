// BgmFavorite
// Models for locally stored favorite records and UI display helpers.

import Foundation
#if canImport(UIKit)
import UIKit
#endif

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

    /// SF Symbol name representing this collection state.
    public var symbolName: String {
        switch self {
        case .wish: return "bookmark.fill"
        case .doing: return "play.circle.fill"
        case .collect: return "checkmark.circle.fill"
        case .onHold: return "pause.circle.fill"
        case .dropped: return "xmark.circle.fill"
        }
    }
}

#if canImport(UIKit)
public extension FavoriteStatus {
    /// Semantic accent color used for status badges and controls.
    var accentColor: UIColor {
        switch self {
        case .wish: return .systemPink
        case .doing: return .systemBlue
        case .collect: return .systemGreen
        case .onHold: return .systemOrange
        case .dropped: return .systemGray
        }
    }
}
#endif

/// Filter selection for the favorites list.
public enum FavoriteFilter: Equatable, Hashable, Sendable {
    case all
    case status(FavoriteStatus)

    /// Ordered filter options shown in the favorites filter bar.
    public static let allFilters: [FavoriteFilter] = [.all] + FavoriteStatus.allCases.map { .status($0) }

    /// Chinese label for display.
    public var displayName: String {
        switch self {
        case .all: return "全部"
        case .status(let status): return status.displayName
        }
    }

    /// Returns entries matching this filter, preserving their original order.
    public func filter(_ entries: [FavoriteEntry]) -> [FavoriteEntry] {
        switch self {
        case .all:
            return entries
        case .status(let status):
            return entries.filter { $0.status == status }
        }
    }
}

/// Optional subject display metadata resolved externally from `subjectID`.
public struct FavoriteSubjectMetadata: Equatable, Sendable {
    public let title: String
    public let coverURL: URL?
    public let airDate: String?
    public let ratingScore: Double?
    public let ratingTotal: Int?

    public init(
        title: String,
        coverURL: URL? = nil,
        airDate: String? = nil,
        ratingScore: Double? = nil,
        ratingTotal: Int? = nil
    ) {
        self.title = title
        self.coverURL = coverURL
        self.airDate = airDate
        self.ratingScore = ratingScore
        self.ratingTotal = ratingTotal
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
