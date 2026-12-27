import Foundation

/// Errors produced while unpacking, validating, or executing a search source module.
public enum SourceParserError: Error, LocalizedError, Equatable, Sendable {
    case invalidZipArchive(String)
    case zipEntryLimitExceeded(String)
    case unsafeArchivePath(String)
    case missingManifest
    case invalidYAML(line: Int, message: String)
    case invalidManifest(String)
    case incompatibleParserVersion(requiredRange: String, currentVersion: String)
    case missingScriptFile(String)
    case signatureVerificationFailed(String)
    case updateValidationFailed(String)
    case storageFailure(String)
    case invalidRequestConfiguration(String)
    case networkFailure(String)
    case httpRequestLimitExceeded(Int)
    case scriptExecutionFailed(function: String, message: String)
    case invalidScriptOutput(function: String, message: String)
    case featureNotConfigured(String)
    case cookieVerificationNotConfigured
    case headlessWebViewExecutionFailed(stage: SourceHeadlessWebViewStage, message: String)
    case headlessWebViewTimedOut(stage: SourceHeadlessWebViewStage, seconds: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidZipArchive(let detail):
            return "无效的搜索源压缩包：\(detail)"
        case .zipEntryLimitExceeded(let detail):
            return "搜索源压缩包超出大小或数量限制：\(detail)"
        case .unsafeArchivePath(let path):
            return "搜索源压缩包包含不安全的路径：\(path)"
        case .missingManifest:
            return "搜索源压缩包内缺少 manifest.yaml 或 manifest.yml 清单文件。"
        case .invalidYAML(let line, let message):
            return "搜索源 YAML 清单解析失败（第 \(line) 行）：\(message)"
        case .invalidManifest(let detail):
            return "搜索源清单配置无效：\(detail)"
        case .incompatibleParserVersion(let requiredRange, let currentVersion):
            return "当前解析器版本（\(currentVersion)）不满足搜索源要求的版本范围（\(requiredRange)）。"
        case .missingScriptFile(let path):
            return "搜索源压缩包内缺少脚本文件：\(path)"
        case .signatureVerificationFailed(let detail):
            return "搜索源签名校验失败：\(detail)"
        case .updateValidationFailed(let detail):
            return "搜索源更新校验失败：\(detail)"
        case .storageFailure(let detail):
            return "搜索源持久化存储读写失败：\(detail)"
        case .invalidRequestConfiguration(let detail):
            return "搜索源请求配置无效：\(detail)"
        case .networkFailure(let detail):
            return "搜索源网络请求失败：\(detail)"
        case .httpRequestLimitExceeded(let limit):
            return "搜索源单次解析发起的 HTTP 请求次数超出上限（\(limit) 次）。"
        case .scriptExecutionFailed(let function, let message):
            return "搜索源脚本函数 \(function) 执行出错：\(message)"
        case .invalidScriptOutput(let function, let message):
            return "搜索源脚本函数 \(function) 返回的数据格式无效：\(message)"
        case .featureNotConfigured(let feature):
            return "搜索源未配置功能：\(feature)"
        case .cookieVerificationNotConfigured:
            return "搜索源未配置 Cookie 验证信息。"
        case .headlessWebViewExecutionFailed(let stage, let message):
            return "搜索源无头浏览器（\(stage.displayName)）执行失败：\(message)"
        case .headlessWebViewTimedOut(let stage, let seconds):
            return "搜索源无头浏览器（\(stage.displayName)）执行超时（\(seconds) 秒）。"
        }
    }
}
