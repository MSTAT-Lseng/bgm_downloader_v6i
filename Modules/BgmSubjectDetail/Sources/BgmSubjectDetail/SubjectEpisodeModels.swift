// BgmSubjectDetail
// Response models for GET /v0/episodes (operation getEpisodes, schemas Episode / Paged[Episode]).
// Field definitions follow https://bangumi.github.io/api/#/章节/getEpisodes and the OpenAPI v0 spec.

import Foundation

/// Chapter type (`EpType` in the API spec).
public enum SubjectEpisodeType: Int, Codable, CaseIterable, Sendable {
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

    /// Short Chinese label for compact UI controls such as filter chips.
    public var shortTitle: String {
        switch self {
        case .mainStory: return "本篇"
        case .special: return "SP"
        case .opening: return "OP"
        case .ending: return "ED"
        case .preview: return "预告"
        case .mad: return "MAD"
        case .other: return "其他"
        }
    }

    /// Full Chinese label for detail views.
    public var fullTitle: String {
        switch self {
        case .mainStory: return "本篇"
        case .special: return "特别篇"
        case .opening: return "OP"
        case .ending: return "ED"
        case .preview: return "预告"
        case .mad: return "MAD"
        case .other: return "其他"
        }
    }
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

/// Broadcast status of an episode relative to a reference date.
public enum SubjectEpisodeAirStatus: Equatable, Sendable {
    /// Already aired before the reference date.
    case aired
    /// Airing on the reference date.
    case airingToday
    /// Not yet aired, or air date is empty/unparseable.
    case upcoming
}

public extension SubjectEpisode {
    /// Typed chapter type, or `nil` for an unrecognized raw value.
    var episodeType: SubjectEpisodeType? {
        SubjectEpisodeType(rawValue: type)
    }

    /// Formatted episode number derived from `sort`, stripping redundant `.0` decimals.
    var displayNumber: String {
        Self.formatEpisodeNumber(sort)
    }

    /// Compact episode label used in navigation titles and accessibility text (e.g. `第 6 话`, `SP 1`).
    var episodeLabel: String {
        switch episodeType {
        case .mainStory:
            return "第 \(displayNumber) 话"
        case let known?:
            return "\(known.shortTitle) \(displayNumber)"
        case nil:
            return "第 \(displayNumber) 话"
        }
    }

    /// Chinese title when non-empty, otherwise the trimmed original title.
    var displayTitle: String {
        let trimmedCn = nameCn.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCn.isEmpty {
            return trimmedCn
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Trimmed original title when both `nameCn` and `name` are non-empty and differ.
    var distinctOriginalTitle: String? {
        let trimmedCn = nameCn.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCn.isEmpty, !trimmedName.isEmpty, trimmedCn != trimmedName else {
            return nil
        }
        return trimmedName
    }

    /// Display duration string, falling back to `durationSeconds` when raw `duration` is empty.
    var formattedDuration: String? {
        let trimmed = duration.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        guard let seconds = durationSeconds, seconds > 0 else {
            return nil
        }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let remainingSeconds = seconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
        }
        return String(format: "%02d:%02d", minutes, remainingSeconds)
    }

    /// Normalized episode description with unified line endings and trimmed outer whitespace.
    var normalizedDescription: String {
        desc
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Broadcast status computed from `airdate` relative to the given date and calendar.
    func airStatus(
        relativeTo referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> SubjectEpisodeAirStatus {
        let trimmed = airdate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .upcoming }

        let parts = trimmed.split(separator: "-", omittingEmptySubsequences: false)
        let today = calendar.dateComponents([.year, .month, .day], from: referenceDate)
        guard let todayYear = today.year, let todayMonth = today.month, let todayDay = today.day else {
            return .upcoming
        }

        switch parts.count {
        case 3:
            guard let year = Int(parts[0]),
                  let month = Int(parts[1]),
                  let day = Int(parts[2]),
                  Self.isValidCalendarDate(year: year, month: month, day: day, calendar: calendar) else {
                return .upcoming
            }
            let episodeTuple = (year, month, day)
            let todayTuple = (todayYear, todayMonth, todayDay)
            if episodeTuple < todayTuple {
                return .aired
            } else if episodeTuple == todayTuple {
                return .airingToday
            } else {
                return .upcoming
            }

        case 2:
            guard let year = Int(parts[0]),
                  let month = Int(parts[1]),
                  (1...12).contains(month) else {
                return .upcoming
            }
            return (year, month) < (todayYear, todayMonth) ? .aired : .upcoming

        case 1:
            guard parts[0].count == 4, let year = Int(parts[0]) else {
                return .upcoming
            }
            return year < todayYear ? .aired : .upcoming

        default:
            return .upcoming
        }
    }

    private static func isValidCalendarDate(year: Int, month: Int, day: Int, calendar: Calendar) -> Bool {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard let date = calendar.date(from: components) else { return false }
        let resolved = calendar.dateComponents([.year, .month, .day], from: date)
        return resolved.year == year && resolved.month == month && resolved.day == day
    }

    private static func formatEpisodeNumber(_ value: Double) -> String {
        guard value.isFinite else { return "" }
        if value.truncatingRemainder(dividingBy: 1) == 0,
           value >= Double(Int.min),
           value <= Double(Int.max) {
            return String(Int(value))
        }
        var formatted = String(format: "%.2f", value)
        while formatted.last == "0" {
            formatted.removeLast()
        }
        if formatted.last == "." {
            formatted.removeLast()
        }
        return formatted
    }
}

/// A paginated episode list (schema `Paged[Episode]`).
public struct SubjectEpisodePage: Codable, Equatable, Sendable {
    public let total: Int
    public let limit: Int
    public let offset: Int
    public let data: [SubjectEpisode]

    public enum CodingKeys: String, CodingKey {
        case total
        case limit
        case offset
        case data
    }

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

