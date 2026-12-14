import Foundation

/// Errors produced while fetching or parsing Bangumi comments.
public enum CommentsError: Error, Equatable, LocalizedError {
    case invalidSubjectID(Int)
    case invalidURL
    case requestFailed(String)
    case unexpectedStatusCode(Int)
    case parseFailed(String)
    case exhaustedRetries

    public var errorDescription: String? {
        switch self {
        case .invalidSubjectID(let id):
            return "无效的番剧 ID：\(id)"
        case .invalidURL:
            return "无法构造评论页面地址"
        case .requestFailed(let message):
            return "获取评论失败：\(message)"
        case .unexpectedStatusCode(let code):
            return "服务器返回了意外的状态码：\(code)"
        case .parseFailed(let message):
            return "解析评论失败：\(message)"
        case .exhaustedRetries:
            return "多次重试后仍未能获取评论页面"
        }
    }
}
