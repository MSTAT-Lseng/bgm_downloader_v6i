// BgmSubjectDetail
// Response models for GET /v0/episodes (operation getEpisodes, schemas Episode / Paged[Episode]).
// Field definitions follow https://bangumi.github.io/api/#/章节/getEpisodes and the OpenAPI v0 spec.

import Foundation

/// Chapter type (`EpType` in the API spec).
public enum SubjectEpisodeType: Int, Codable, Sendable {
    /// 本篇 (main story).
    case mainStory = 0
    /// 特别篇 (special).
    case special = 1
    /// OP.
    case opening = 2
    /// ED.
    case ending = 3
    /// 预告/宣传/广告 (preview / trailer / advertisement).
    case preview = 4
    /// MAD.
    case mad = 5
    /// 其他 (other).
    case other = 6
}

/// A single chapter returned by `GET /v0/episodes` (schema `Episode`).
public struct SubjectEpisode: Codable, Equatable, Sendable {
    public let id: Int
    /// Raw chapter type. Use `episodeType` for a typed value.
    public let type: Int
    public let name: String
    public let nameCn: String
    /// Sort order among chapters of the same type, and the episode number.
    public let sort: Double
    /// Episode number within the subject, starting at 1. Meaningless for non-main-story chapters.
    public let ep: Double?
    /// Air date string; may be empty.
    public let airdate: String
    public let comment: Int
    /// Raw duration string as entered on the wiki; may be empty.
    public let duration: String
    /// Chapter description; may be empty.
    public let desc: String
    /// Disc number for music tracks.
    public let disc: Int
    /// Server-parsed duration in seconds; `0` when the server cannot parse it.
    public let durationSeconds: Int?
    /// Owning subject ID; not present in every response.
    public let subjectID: Int?

    public enum CodingKeys: String, CodingKey {
        case id
        case type
        case name
        case nameCn = "name_cn"
        case sort
        case ep
        case airdate
        case comment
        case duration
        case desc
        case disc
        case durationSeconds = "duration_seconds"
        case subjectID = "subject_id"
    }

    public init(
        id: Int,
        type: Int,
        name: String,
        nameCn: String,
        sort: Double,
        ep: Double?,
        airdate: String,
        comment: Int,
        duration: String,
        desc: String,
        disc: Int,
        durationSeconds: Int?,
        subjectID: Int?
    ) {
        self.id = id
        self.type = type
        self.name = name
        self.nameCn = nameCn
        self.sort = sort
        self.ep = ep
        self.airdate = airdate
        self.comment = comment
        self.duration = duration
        self.desc = desc
        self.disc = disc
        self.durationSeconds = durationSeconds
        self.subjectID = subjectID
    }
}

public extension SubjectEpisode {
    /// Typed chapter type, or `nil` for an unrecognized raw value.
    var episodeType: SubjectEpisodeType? {
        SubjectEpisodeType(rawValue: type)
    }
}

/// A paginated episode list (schema `Paged[Episode]`).
public struct SubjectEpisodePage: Codable, Equatable, Sendable {
    public let total: Int
    public let limit: Int
    public let offset: Int
    public let data: [SubjectEpisode]

    public init(total: Int, limit: Int, offset: Int, data: [SubjectEpisode]) {
        self.total = total
        self.limit = limit
        self.offset = offset
        self.data = data
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // The API documents defaults of 0 / 0 / 0 / [] for these fields; tolerate omission.
        total = try container.decodeIfPresent(Int.self, forKey: .total) ?? 0
        limit = try container.decodeIfPresent(Int.self, forKey: .limit) ?? 0
        offset = try container.decodeIfPresent(Int.self, forKey: .offset) ?? 0
        data = try container.decodeIfPresent([SubjectEpisode].self, forKey: .data) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(total, forKey: .total)
        try container.encode(limit, forKey: .limit)
        try container.encode(offset, forKey: .offset)
        try container.encode(data, forKey: .data)
    }
}

