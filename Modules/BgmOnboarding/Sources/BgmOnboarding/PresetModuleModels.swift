// BgmOnboarding
// Models and errors for the remote preset search source module catalog.

import Foundation

/// Release channel grouping within `preset_list.json`.
public enum PresetModuleChannel: String, Codable, Equatable, Sendable {
    case stable
    case beta

    public var displayTitle: String {
        switch self {
        case .stable:
            return "稳定版"
        case .beta:
            return "测试版"
        }
    }
}

/// One recommended search source module entry fetched from `preset_list.json`.
public struct PresetModuleItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String { package }

    public let name: String
    public let package: String
    public let versionName: String
    public let versionCode: Int
    public let compatible: String?
    public let description: String
    public let icon: String?
    public let download: String

    public init(
        name: String,
        package: String,
        versionName: String,
        versionCode: Int,
        compatible: String? = nil,
        description: String,
        icon: String? = nil,
        download: String
    ) {
        self.name = name
        self.package = package
        self.versionName = versionName
        self.versionCode = versionCode
        self.compatible = compatible
        self.description = description
        self.icon = icon
        self.download = download
    }

    /// Resolved HTTP(S) download URL with template placeholders substituted.
    public var resolvedDownloadURL: URL? {
        let resolved = resolvePlaceholders(in: download).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: resolved),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }

    /// Resolved icon URL with template placeholders substituted, upgrading `http` to `https`.
    public var resolvedIconURL: URL? {
        guard let rawIcon = icon else { return nil }
        let resolved = resolvePlaceholders(in: rawIcon).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolved.isEmpty, let url = URL(string: resolved) else {
            return nil
        }
        if url.scheme?.lowercased() == "http",
           var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.scheme = "https"
            return components.url ?? url
        }
        return url
    }

    private func resolvePlaceholders(in raw: String) -> String {
        raw
            .replacingOccurrences(of: "${versionName}", with: versionName)
            .replacingOccurrences(of: "${versionCode}", with: String(versionCode))
            .replacingOccurrences(of: "${package}", with: package)
    }
}

/// Top-level catalog decoded from `preset_list.json`.
public struct PresetModuleCatalog: Codable, Equatable, Sendable {
    public let stable: [PresetModuleItem]
    public let beta: [PresetModuleItem]

    public init(stable: [PresetModuleItem] = [], beta: [PresetModuleItem] = []) {
        self.stable = stable
        self.beta = beta
    }

    private enum CodingKeys: String, CodingKey {
        case stable
        case beta
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.stable = try container.decodeIfPresent([PresetModuleItem].self, forKey: .stable) ?? []
        self.beta = try container.decodeIfPresent([PresetModuleItem].self, forKey: .beta) ?? []
    }

    public var allModules: [PresetModuleItem] {
        stable + beta
    }

    public var isEmpty: Bool {
        stable.isEmpty && beta.isEmpty
    }
}

/// Errors raised when fetching or resolving preset source modules.
public enum PresetModuleError: LocalizedError, Sendable {
    case invalidResponse
    case httpStatus(Int)
    case decodingFailed(String)
    case networkFailure(String)
    case invalidDownloadURL(String)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "收到无效的网络响应。"
        case .httpStatus(let code):
            return "服务器返回异常状态码（HTTP \(code)）。"
        case .decodingFailed(let detail):
            return "解析推荐模块列表失败：\(detail)"
        case .networkFailure(let detail):
            return "网络请求失败：\(detail)"
        case .invalidDownloadURL(let rawURL):
            return "模块下载地址无效：\(rawURL)"
        }
    }
}
