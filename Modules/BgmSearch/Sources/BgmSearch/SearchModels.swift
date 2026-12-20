// BgmSearch
// Response models for POST /v0/search/subjects.
// Field definitions follow https://bangumi.github.io/api/#/条目/searchSubjects.

import Foundation

/// Cover image URLs of a search result. Individual variants may be absent.
public struct SearchImages: Codable, Equatable, Sendable {
    public let large: String?
    public let common: String?
    public let medium: String?
    public let small: String?
    public let grid: String?

    public init(large: String?, common: String?, medium: String?, small: String?, grid: String?) {
        self.large = large
        self.common = common
        self.medium = medium
        self.small = small
        self.grid = grid
    }
}

/// Rating of a search result.
public struct SearchRating: Codable, Equatable, Sendable {
    /// Ranking position among all subjects.
    public let rank: Int?
    /// Total number of ratings.
    public let total: Int?
    /// Number of votes per score, keyed by `"1"` through `"10"`.
    public let count: [String: Int]?
    /// Average score.
    public let score: Double?

    public init(rank: Int?, total: Int?, count: [String: Int]?, score: Double?) {
        self.rank = rank
        self.total = total
        self.count = count
        self.score = score
    }
}

/// One subject returned by the search endpoint.
///
/// Only the fields needed by the search result list and the detail page preview are modeled.
public struct SearchSubject: Codable, Equatable, Sendable {
    /// Subject ID.
    public let id: Int
    /// Original title.
    public let name: String
    /// Chinese title; may be absent or empty.
    public let nameCn: String?
    /// Air date in `YYYY-MM-DD` format; may be absent.
    public let date: String?
    /// Cover images; may be absent.
    public let images: SearchImages?
    /// Rating; may be absent.
    public let rating: SearchRating?

    public enum CodingKeys: String, CodingKey {
        case id
        case name
        case nameCn = "name_cn"
        case date
        case images
        case rating
    }

    public init(
        id: Int,
        name: String,
        nameCn: String?,
        date: String?,
        images: SearchImages?,
        rating: SearchRating?
    ) {
        self.id = id
        self.name = name
        self.nameCn = nameCn
        self.date = date
        self.images = images
        self.rating = rating
    }
}

/// One page of search results.
public struct SearchSubjectPage: Codable, Equatable, Sendable {
    /// Subjects on this page.
    public let data: [SearchSubject]
    /// Total number of matching subjects.
    public let total: Int
    /// Page size applied by the server.
    public let limit: Int
    /// Offset of this page.
    public let offset: Int

    public init(data: [SearchSubject], total: Int, limit: Int, offset: Int) {
        self.data = data
        self.total = total
        self.limit = limit
        self.offset = offset
    }
}

public extension SearchSubject {
    /// Chinese title when available, otherwise the original title.
    var displayTitle: String {
        let trimmed = nameCn?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? name : trimmed
    }

    /// Preferred cover image URL, preferring the largest variant and upgrading `http`
    /// to `https` to comply with App Transport Security.
    var preferredCoverURL: URL? {
        let candidates = [
            images?.large,
            images?.common,
            images?.medium,
            images?.small,
            images?.grid,
        ]

        for candidate in candidates {
            guard let raw = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty,
                  var components = URLComponents(string: raw)
            else {
                continue
            }
            if components.scheme?.lowercased() == "http" {
                components.scheme = "https"
            }
            if let url = components.url {
                return url
            }
        }
        return nil
    }
}
