// BgmSubjectDetail
// Response models for GET /v0/subjects/{subject_id}/characters (getRelatedCharactersBySubjectId).

import Foundation

/// Image URLs shared by characters and actors (schema `PersonImages`).
public struct SubjectPersonImages: Codable, Equatable, Sendable {
    public let large: String
    public let medium: String
    public let small: String
    public let grid: String

    public init(large: String, medium: String, small: String, grid: String) {
        self.large = large
        self.medium = medium
        self.small = small
        self.grid = grid
    }
}

/// An actor credited for a character in this subject (schema `Person`).
public struct SubjectCharacterActor: Codable, Equatable, Sendable {
    public let id: Int
    public let name: String
    /// Person type: 1 individual, 2 corporation, 3 association.
    public let type: Int
    public let career: [String]
    public let images: SubjectPersonImages?
    public let shortSummary: String
    public let locked: Bool

    private enum CodingKeys: String, CodingKey {
        case id, name, type, career, images, locked
        case shortSummary = "short_summary"
    }

    public init(
        id: Int,
        name: String,
        type: Int,
        career: [String],
        images: SubjectPersonImages?,
        shortSummary: String,
        locked: Bool
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.career = career
        self.images = images
        self.shortSummary = shortSummary
        self.locked = locked
    }
}

/// A character and its role in a specific subject (schema `RelatedCharacter`).
public struct SubjectCharacter: Codable, Equatable, Sendable {
    public let id: Int
    public let name: String
    public let summary: String
    /// Character type: 1 character, 2 mechanic, 3 ship, 4 organization.
    public let type: Int
    public let images: SubjectPersonImages?
    public let relation: String
    public let actors: [SubjectCharacterActor]

    public init(
        id: Int,
        name: String,
        summary: String,
        type: Int,
        images: SubjectPersonImages?,
        relation: String,
        actors: [SubjectCharacterActor] = []
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.type = type
        self.images = images
        self.relation = relation
        self.actors = actors
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        summary = try container.decode(String.self, forKey: .summary)
        type = try container.decode(Int.self, forKey: .type)
        images = try container.decodeIfPresent(SubjectPersonImages.self, forKey: .images)
        relation = try container.decode(String.self, forKey: .relation)
        actors = try container.decodeIfPresent([SubjectCharacterActor].self, forKey: .actors) ?? []
    }
}

public extension SubjectPersonImages {
    /// Preferred URL for compact avatars, upgrading `http` to `https` for ATS compliance.
    var preferredAvatarURL: URL? {
        Self.resolvePreferredURL(from: [medium, large, grid, small])
    }

    /// Preferred URL for larger detail portraits, upgrading `http` to `https` for ATS compliance.
    var preferredDetailImageURL: URL? {
        Self.resolvePreferredURL(from: [large, medium, grid, small])
    }

    private static func resolvePreferredURL(from candidates: [String]) -> URL? {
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
}

public extension SubjectCharacter {
    /// Trimmed character name with a Chinese fallback when empty.
    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未知角色" : trimmed
    }

    /// Trimmed role relation label (e.g. `"主角"`, `"配角"`).
    var trimmedRelation: String {
        relation.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Non-empty trimmed display names of credited actors in API order.
    var actorDisplayNames: [String] {
        actors.compactMap { actor in
            let trimmed = actor.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    /// First credited actor's display name, if any.
    var primaryActorName: String? {
        actorDisplayNames.first
    }

    /// Compact subtitle combining role relation and primary actor (e.g. `"主角 · 声优名"`).
    var subtitleText: String {
        let role = trimmedRelation
        let actor = primaryActorName ?? ""
        if !role.isEmpty && !actor.isEmpty {
            return "\(role) · \(actor)"
        }
        return role.isEmpty ? actor : role
    }

    /// Summary with normalized line endings and trimmed surrounding whitespace.
    var normalizedSummary: String {
        summary
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Localized label for Bangumi's raw character `type` integer.
    var characterTypeDisplayName: String {
        switch type {
        case 1: return "角色"
        case 2: return "机体"
        case 3: return "舰船"
        case 4: return "组织"
        default: return "其他"
        }
    }
}
