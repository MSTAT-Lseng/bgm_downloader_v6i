import BgmSourceParser
import Foundation

/// Errors thrown while installing, updating, loading, or managing search source modules.
public enum SourceModuleError: Error, LocalizedError, Equatable, Sendable {
    case invalidURL(String)
    case fileReadFailed(String)
    case sourceNotFound(String)
    case alreadyInstalledSameOrNewer(
        packageName: String,
        installedVersionName: String,
        installedVersionCode: Int,
        candidateVersionCode: Int
    )
    case updateURLNotConfigured(String)
    case invalidUpdateManifest(String)
    case updatePackageNameMismatch(expected: String, actual: String)
    case updateDownloadHashMismatch(expected: String, actual: String)
    case networkFailure(String)
    case downloadSizeExceeded(Int)
    case persistenceFailed(String)
    case parserError(SourceParserError)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "无效的链接地址：\(raw)"
        case .fileReadFailed(let detail):
            return "读取搜索源压缩包失败：\(detail)"
        case .sourceNotFound(let packageName):
            return "未找到包名为 \(packageName) 的已安装搜索源。"
        case .alreadyInstalledSameOrNewer(_, let installedVersionName, let installedCode, let candidateCode):
            return "已安装相同或更高版本的该搜索源（当前 \(installedVersionName) / 版本代码 \(installedCode)，导入包版本代码 \(candidateCode)）。"
        case .updateURLNotConfigured(let name):
            return "搜索源“\(name)”未配置检测更新地址。"
        case .invalidUpdateManifest(let detail):
            return "远程更新清单格式无效：\(detail)"
        case .updatePackageNameMismatch(let expected, let actual):
            return "更新包包名不匹配（期望 \(expected)，实际为 \(actual)）。"
        case .updateDownloadHashMismatch(let expected, let actual):
            return "更新包 SHA-256 校验不一致（期望 \(expected)，实际 \(actual)）。"
        case .networkFailure(let detail):
            return "网络请求失败：\(detail)"
        case .downloadSizeExceeded(let maxBytes):
            let mb = maxBytes / (1024 * 1024)
            return "下载的搜索源压缩包大小超出限制（上限 \(mb) MB）。"
        case .persistenceFailed(let detail):
            return "保存搜索源管理数据失败：\(detail)"
        case .parserError(let underlying):
            return underlying.errorDescription ?? String(describing: underlying)
        }
    }
}
