// BgmURLRewrite
// Codable model for a single URL rewrite rule.

import Foundation

/// A single URL rewrite rule stored in match order.
public struct URLRewriteRule: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var name: String
    public var originalURLPattern: String
    public var replacementURL: String
    public var version: Int
    public var isBuiltIn: Bool
    public let createdAt: Date

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case originalURLPattern = "original_url"
        case replacementURL = "replacement_url"
        case version
        case isBuiltIn = "is_built_in"
        case createdAt = "created_at"
    }

    public init(
        id: UUID = UUID(),
        name: String,
        originalURLPattern: String,
        replacementURL: String,
        version: Int = 1,
        isBuiltIn: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.originalURLPattern = originalURLPattern
        self.replacementURL = replacementURL
        self.version = version
        self.isBuiltIn = isBuiltIn
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        originalURLPattern = try container.decode(String.self, forKey: .originalURLPattern)
        replacementURL = try container.decodeIfPresent(String.self, forKey: .replacementURL) ?? ""
        version = try container.decode(Int.self, forKey: .version)
        isBuiltIn = try container.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}
