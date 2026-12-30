// BgmDownload
// Localized errors for video download, HLS parsing, decryption, and remuxing.

import Foundation

public enum DownloadError: Error, Equatable, LocalizedError, Sendable {
    case resolverNotConfigured
    case invalidStreamURL(String)
    case httpStatus(Int)
    case invalidHTMLResponse
    case networkFailure(String)
    case emptyResponse
    case incompleteDownload(received: Int64, expected: Int64)
    case invalidPlaylist(String)
    case liveStreamUnsupported
    case unsupportedDRM(String)
    case keyFetchFailed(String)
    case decryptionFailed(String)
    case muxingFailed(String)
    case fileOperationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .resolverNotConfigured:
            return "未配置视频链接解析器"
        case .invalidStreamURL(let raw):
            return "不支持的视频链接：\(raw)"
        case .httpStatus(let code):
            return "服务器返回错误状态码（HTTP \(code)）"
        case .invalidHTMLResponse:
            return "服务器返回了网页内容而非视频文件"
        case .networkFailure(let message):
            return "网络请求失败：\(message)"
        case .emptyResponse:
            return "下载内容为空"
        case .incompleteDownload(let received, let expected):
            return "下载不完整（已接收 \(received) / \(expected) 字节）"
        case .invalidPlaylist(let message):
            return "播放列表格式无效：\(message)"
        case .liveStreamUnsupported:
            return "暂不支持下载直播流"
        case .unsupportedDRM(let method):
            return "暂不支持加密方式 \(method)"
        case .keyFetchFailed(let message):
            return "解密密钥获取失败：\(message)"
        case .decryptionFailed(let message):
            return "分片解密失败：\(message)"
        case .muxingFailed(let message):
            return "视频封装失败：\(message)"
        case .fileOperationFailed(let message):
            return "文件操作失败：\(message)"
        }
    }
}
