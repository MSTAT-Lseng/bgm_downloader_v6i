// BgmImportExport
// Errors raised while building or reading an import/export archive.

import Foundation

public enum ImportExportError: Error, Equatable, LocalizedError, Sendable {
    /// The picked file could not be read from disk.
    case fileReadFailed(String)
    /// The picked file is neither an import/export archive, a favorites file, nor a search source package.
    case unsupportedPayload(String)
    /// The archive could not be opened or read.
    case unreadableArchive(String)
    /// The archive manifest is missing or malformed.
    case malformedManifest(String)
    /// The archive was produced by an unsupported format version.
    case unsupportedFormatVersion(Int)
    /// The archive could not be created.
    case exportFailed(String)

    public var errorDescription: String? {
        switch self {
        case .fileReadFailed(let detail):
            return "读取文件失败：\(detail)"
        case .unsupportedPayload(let name):
            return "无法识别文件“\(name)”：既不是导入导出压缩包，也不是收藏文件或搜索源压缩包。"
        case .unreadableArchive(let detail):
            return "无法打开压缩包：\(detail)"
        case .malformedManifest(let detail):
            return "导入导出清单文件无效：\(detail)"
        case .unsupportedFormatVersion(let version):
            return "不支持的导入导出格式版本：\(version)。"
        case .exportFailed(let detail):
            return "生成导出压缩包失败：\(detail)"
        }
    }
}
