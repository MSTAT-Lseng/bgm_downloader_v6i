// BgmFavorite
// Errors raised by the local favorite store.

import Foundation

public enum FavoriteStoreError: Error, Equatable, LocalizedError {
    /// The subject ID was less than 1.
    case invalidSubjectID(Int)
    /// The rating was outside the supported range of 1 through 10.
    case invalidRating(Int)
    /// The backing file existed but could not be read.
    case loadFailed(URL, String)
    /// The backing file did not contain a valid favorites list.
    case corruptedFile(URL)
    /// The favorites list could not be encoded or written.
    case saveFailed(URL, String)

    public var errorDescription: String? {
        switch self {
        case .invalidSubjectID(let id):
            return "无效的条目 ID：\(id)"
        case .invalidRating(let rating):
            return "无效的评分：\(rating)（有效范围为 1 到 10）"
        case .loadFailed(let url, let detail):
            return "读取收藏数据失败（\(url.lastPathComponent)）：\(detail)"
        case .corruptedFile(let url):
            return "收藏数据已损坏（\(url.lastPathComponent)）"
        case .saveFailed(let url, let detail):
            return "保存收藏数据失败（\(url.lastPathComponent)）：\(detail)"
        }
    }
}
