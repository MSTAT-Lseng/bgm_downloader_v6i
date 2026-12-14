import Foundation

/// Interest filter that maps to the `interest_type` query parameter on the comments page.
public enum CommentInterestType: String, Sendable, CaseIterable {
    case all
    case wishes
    case collections
    case doings
    case onHold = "on_hold"
    case dropped

    /// Chinese label shown on the filter chip.
    public var displayName: String {
        switch self {
        case .all: return "全部"
        case .wishes: return "想看"
        case .collections: return "看过"
        case .doings: return "在看"
        case .onHold: return "搁置"
        case .dropped: return "抛弃"
        }
    }
}

/// Pagination information extracted from the comments page.
public struct CommentPageInfo: Equatable, Sendable {
    public let page: Int
    public let totalPages: Int

    public init(page: Int, totalPages: Int) {
        self.page = page
        self.totalPages = totalPages
    }
}

/// A single 吐槽 (short comment) on a Bangumi subject.
public struct BangumiComment: Equatable, Sendable {
    public let commentID: Int?
    public let subjectID: Int
    public let subjectTitle: String
    public let username: String
    public let userID: Int?
    public let userURL: String
    public let rating: Int?
    public let interestStatus: String?
    public let postedAt: String?
    public let postedAtRaw: String
    public let text: String
    public let likes: Int
    public let likeEmojis: [String]
    public let page: Int

    public init(
        commentID: Int? = nil,
        subjectID: Int,
        subjectTitle: String = "",
        username: String,
        userID: Int? = nil,
        userURL: String = "",
        rating: Int? = nil,
        interestStatus: String? = nil,
        postedAt: String? = nil,
        postedAtRaw: String = "",
        text: String,
        likes: Int = 0,
        likeEmojis: [String] = [],
        page: Int = 1
    ) {
        self.commentID = commentID
        self.subjectID = subjectID
        self.subjectTitle = subjectTitle
        self.username = username
        self.userID = userID
        self.userURL = userURL
        self.rating = rating
        self.interestStatus = interestStatus
        self.postedAt = postedAt
        self.postedAtRaw = postedAtRaw
        self.text = text
        self.likes = likes
        self.likeEmojis = likeEmojis
        self.page = page
    }
}
