// BgmCalendar
// Response models for the daily broadcast endpoint (GET /calendar).
// Field definitions follow https://bangumi.github.io/api/#/条目/getCalendar and Legacy_SubjectSmall.

import Foundation

/// Broadcast weekday information.
public struct CalendarWeekday: Codable, Equatable, Sendable {
    /// English abbreviation, e.g. `Mon`.
    public let en: String
    /// Chinese name, e.g. `星期一`.
    public let cn: String
    /// Japanese name, e.g. `月耀日`.
    public let ja: String
    /// Weekday number: 1 is Monday, 7 is Sunday.
    public let id: Int

    public init(en: String, cn: String, ja: String, id: Int) {
        self.en = en
        self.cn = cn
        self.ja = ja
        self.id = id
    }
}

/// Cover image URLs for a subject. This field may be `null` in the response.
public struct CalendarImages: Codable, Equatable, Sendable {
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

/// Rating information for a subject.
public struct CalendarRating: Codable, Equatable, Sendable {
    /// Total number of ratings.
    public let total: Int?
    /// Number of votes per score, keyed by `"1"` through `"10"`.
    public let count: [String: Int]?
    /// Average score.
    public let score: Double?

    public init(total: Int?, count: [String: Int]?, score: Double?) {
        self.total = total
        self.count = count
        self.score = score
    }
}

/// Collection counts for a subject. The API usually returns only a subset of fields.
public struct CalendarCollection: Codable, Equatable, Sendable {
    /// Wishlisted.
    public let wish: Int?
    /// Completed.
    public let collect: Int?
    /// In progress.
    public let doing: Int?
    /// On hold.
    public let onHold: Int?
    /// Dropped.
    public let dropped: Int?

    public enum CodingKeys: String, CodingKey {
        case wish
        case collect
        case doing
        case onHold = "on_hold"
        case dropped
    }

    public init(wish: Int?, collect: Int?, doing: Int?, onHold: Int?, dropped: Int?) {
        self.wish = wish
        self.collect = collect
        self.doing = doing
        self.onHold = onHold
        self.dropped = dropped
    }
}

/// A subject in the daily broadcast schedule (corresponds to `Legacy_SubjectSmall`).
public struct CalendarSubject: Codable, Equatable, Sendable {
    /// Subject ID.
    public let id: Int
    /// URL of the subject on bangumi.
    public let url: String
    /// Subject type: 1 book, 2 anime, 3 music, 4 game, 6 real.
    public let type: Int
    /// Original title.
    public let name: String
    /// Chinese title; may be an empty string.
    public let nameCn: String
    /// Summary; may be an empty string.
    public let summary: String
    /// First air date in `YYYY-MM-DD` format.
    public let airDate: String
    /// Broadcast weekday: 1 is Monday, 7 is Sunday.
    public let airWeekday: Int
    /// Cover images; may be `nil`.
    public let images: CalendarImages?
    /// Number of episodes.
    public let eps: Int?
    /// Number of episodes (synonymous field returned by the API).
    public let epsCount: Int?
    /// Rating.
    public let rating: CalendarRating?
    /// Ranking.
    public let rank: Int?
    /// Collection counts.
    public let collection: CalendarCollection?

    public enum CodingKeys: String, CodingKey {
        case id
        case url
        case type
        case name
        case nameCn = "name_cn"
        case summary
        case airDate = "air_date"
        case airWeekday = "air_weekday"
        case images
        case eps
        case epsCount = "eps_count"
        case rating
        case rank
        case collection
    }

    public init(
        id: Int,
        url: String,
        type: Int,
        name: String,
        nameCn: String,
        summary: String,
        airDate: String,
        airWeekday: Int,
        images: CalendarImages?,
        eps: Int?,
        epsCount: Int?,
        rating: CalendarRating?,
        rank: Int?,
        collection: CalendarCollection?
    ) {
        self.id = id
        self.url = url
        self.type = type
        self.name = name
        self.nameCn = nameCn
        self.summary = summary
        self.airDate = airDate
        self.airWeekday = airWeekday
        self.images = images
        self.eps = eps
        self.epsCount = epsCount
        self.rating = rating
        self.rank = rank
        self.collection = collection
    }
}

/// Subjects for one weekday.
public struct CalendarDay: Codable, Equatable, Sendable {
    public let weekday: CalendarWeekday
    public let items: [CalendarSubject]

    public init(weekday: CalendarWeekday, items: [CalendarSubject]) {
        self.weekday = weekday
        self.items = items
    }
}

public extension CalendarWeekday {
    /// Chinese weekday title for display, falling back to a local mapping when `cn` is empty.
    var displayTitle: String {
        let trimmed = cn.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        switch id {
        case 1: return "星期一"
        case 2: return "星期二"
        case 3: return "星期三"
        case 4: return "星期四"
        case 5: return "星期五"
        case 6: return "星期六"
        case 7: return "星期日"
        default: return en
        }
    }
}

public extension CalendarSubject {
    /// Chinese title when available, otherwise the original title.
    var displayTitle: String {
        let trimmed = nameCn.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? name : trimmed
    }

    /// Preferred cover image URL for card display, preferring the highest-resolution
    /// variant and upgrading to HTTPS when needed.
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
