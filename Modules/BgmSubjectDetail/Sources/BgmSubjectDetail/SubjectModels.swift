// BgmSubjectDetail
// Response models for GET /v0/subjects/{subject_id}.
// Field definitions follow https://bangumi.github.io/api/#/条目/getSubjectById and the `Subject` schema.

import Foundation

/// Cover image URLs of a subject (schema `Images`).
public struct SubjectImages: Codable, Equatable, Sendable {
    public let large: String
    public let common: String
    public let medium: String
    public let small: String
    public let grid: String

    public init(large: String, common: String, medium: String, small: String, grid: String) {
        self.large = large
        self.common = common
        self.medium = medium
        self.small = small
        self.grid = grid
    }
}

/// Rating detail of a subject.
public struct SubjectRating: Codable, Equatable, Sendable {
    /// Ranking position among all subjects.
    public let rank: Int
    /// Total number of ratings.
    public let total: Int
    /// Number of votes per score, keyed by `"1"` through `"10"`.
    public let count: [String: Int]
    /// Average score.
    public let score: Double

    public init(rank: Int, total: Int, count: [String: Int], score: Double) {
        self.rank = rank
        self.total = total
        self.count = count
        self.score = score
    }
}

/// Collection counts of a subject.
public struct SubjectCollection: Codable, Equatable, Sendable {
    public let wish: Int
    public let collect: Int
    public let doing: Int
    public let onHold: Int
    public let dropped: Int

    public enum CodingKeys: String, CodingKey {
        case wish
        case collect
        case doing
        case onHold = "on_hold"
        case dropped
    }

    public init(wish: Int, collect: Int, doing: Int, onHold: Int, dropped: Int) {
        self.wish = wish
        self.collect = collect
        self.doing = doing
        self.onHold = onHold
        self.dropped = dropped
    }
}

/// A wiki tag maintained by Bangumi wiki editors (schema `SubjectTags` item).
public struct SubjectTag: Codable, Equatable, Sendable {
    public let name: String
    /// Number of users who tagged this subject with this tag.
    public let count: Int
    /// Total usage count of this tag across all subjects.
    public let totalCount: Int

    public enum CodingKeys: String, CodingKey {
        case name
        case count
        case totalCount = "total_count"
    }

    public init(name: String, count: Int, totalCount: Int) {
        self.name = name
        self.count = count
        self.totalCount = totalCount
    }
}

/// One key/value item of the subject infobox (schema `WikiV0` item).
///
/// A Bangumi infobox has three shapes, all represented here:
/// - `.string` — a plain string value, e.g. `"话数": "27"`.
/// - `.keyValues` — a list of labelled values, e.g. `"别名": [{ "k": "英文名", "v": "Chobits" }]`.
/// - `.values` — a list of unlabelled values, e.g. `"别名": [{ "v": "Chobits" }]`.
public enum SubjectInfoboxValue: Codable, Equatable, Sendable {
    case string(String)
    case keyValues([SubjectInfoboxKeyValue])
    case values([SubjectInfoboxValueItem])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) {
            self = .string(string)
        } else if let keyValues = try? container.decode([SubjectInfoboxKeyValue].self) {
            self = .keyValues(keyValues)
        } else if let values = try? container.decode([SubjectInfoboxValueItem].self) {
            self = .values(values)
        } else {
            throw DecodingError.typeMismatch(
                SubjectInfoboxValue.self,
                .init(
                    codingPath: container.codingPath,
                    debugDescription: "Expected a string or a list of infobox value items"
                )
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let string): try container.encode(string)
        case .keyValues(let items): try container.encode(items)
        case .values(let items): try container.encode(items)
        }
    }
}

/// A labelled value inside an infobox array entry.
public struct SubjectInfoboxKeyValue: Codable, Equatable, Sendable {
    public let key: String
    public let value: String

    public enum CodingKeys: String, CodingKey {
        case key = "k"
        case value = "v"
    }

    public init(key: String, value: String) {
        self.key = key
        self.value = value
    }
}

/// An unlabelled value inside an infobox array entry.
public struct SubjectInfoboxValueItem: Codable, Equatable, Sendable {
    public let value: String

    public enum CodingKeys: String, CodingKey {
        case value = "v"
    }

    public init(value: String) {
        self.value = value
    }
}

/// One entry of the subject infobox (schema `WikiV0` item).
public struct SubjectInfoboxEntry: Codable, Equatable, Sendable {
    public let key: String
    public let value: SubjectInfoboxValue

    public init(key: String, value: SubjectInfoboxValue) {
        self.key = key
        self.value = value
    }
}

/// Subject type: 1 book, 2 anime, 3 music, 4 game, 6 real. There is no `5`.
public enum SubjectType: Int, Codable, Sendable {
    case book = 1
    case anime = 2
    case music = 3
    case game = 4
    case real = 6
}

/// Full subject detail returned by `GET /v0/subjects/{subject_id}` (schema `Subject`).
public struct SubjectDetail: Codable, Equatable, Sendable {
    public let id: Int
    /// Raw subject type as returned by the API. Use `subjectType` for a typed value.
    public let type: Int
    public let name: String
    public let nameCn: String
    public let summary: String
    /// Whether this is the main entry of a book series.
    public let series: Bool
    public let nsfw: Bool
    public let locked: Bool
    /// Air date in `YYYY-MM-DD` format; optional in practice.
    public let date: String?
    /// Platform such as `TV`, `Web`; optional in practice.
    public let platform: String?
    public let images: SubjectImages
    /// Wiki infobox; optional in practice.
    public let infobox: [SubjectInfoboxEntry]?
    /// Number of volumes, parsed from the wiki for books.
    public let volumes: Int
    /// Number of episodes (for books: chapters), parsed from the wiki.
    public let eps: Int
    /// Number of episodes stored in the database.
    public let totalEpisodes: Int
    public let rating: SubjectRating
    public let collection: SubjectCollection
    /// Tags maintained by wiki editors.
    public let metaTags: [String]
    public let tags: [SubjectTag]

    public enum CodingKeys: String, CodingKey {
        case id
        case type
        case name
        case nameCn = "name_cn"
        case summary
        case series
        case nsfw
        case locked
        case date
        case platform
        case images
        case infobox
        case volumes
        case eps
        case totalEpisodes = "total_episodes"
        case rating
        case collection
        case metaTags = "meta_tags"
        case tags
    }

    public init(
        id: Int,
        type: Int,
        name: String,
        nameCn: String,
        summary: String,
        series: Bool,
        nsfw: Bool,
        locked: Bool,
        date: String?,
        platform: String?,
        images: SubjectImages,
        infobox: [SubjectInfoboxEntry]?,
        volumes: Int,
        eps: Int,
        totalEpisodes: Int,
        rating: SubjectRating,
        collection: SubjectCollection,
        metaTags: [String],
        tags: [SubjectTag]
    ) {
        self.id = id
        self.type = type
        self.name = name
        self.nameCn = nameCn
        self.summary = summary
        self.series = series
        self.nsfw = nsfw
        self.locked = locked
        self.date = date
        self.platform = platform
        self.images = images
        self.infobox = infobox
        self.volumes = volumes
        self.eps = eps
        self.totalEpisodes = totalEpisodes
        self.rating = rating
        self.collection = collection
        self.metaTags = metaTags
        self.tags = tags
    }
}

public extension SubjectDetail {
    /// Typed subject type, or `nil` for an unrecognized raw value.
    var subjectType: SubjectType? {
        SubjectType(rawValue: type)
    }

    /// Chinese title when available, otherwise the original title.
    var displayTitle: String {
        let trimmed = nameCn.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? name : trimmed
    }

    /// Preferred cover URL, preferring the largest variant and upgrading `http` to `https`
    /// to comply with App Transport Security.
    var preferredCoverURL: URL? {
        let candidates = [images.large, images.medium, images.common, images.small, images.grid]
        for candidate in candidates {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, var components = URLComponents(string: trimmed) else {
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

    /// Infobox entries keyed by their wiki key, with the first value used when keys repeat.
    var infoboxByKey: [String: SubjectInfoboxValue] {
        var result: [String: SubjectInfoboxValue] = [:]
        for entry in infobox ?? [] where result[entry.key] == nil {
            result[entry.key] = entry.value
        }
        return result
    }
}
