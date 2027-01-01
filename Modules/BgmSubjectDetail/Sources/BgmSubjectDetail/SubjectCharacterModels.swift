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
