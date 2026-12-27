import BgmSourceParser
import Foundation

/// Cached summary of a source module's three-stage capabilities for fast list/detail rendering.
public struct SourceCapabilitySummary: Codable, Equatable, Sendable {
    public let supportsNativeSearch: Bool
    public let requiresCookieVerification: Bool
    public let hasEpisodesFeature: Bool
    public let supportsNativeEpisodes: Bool
    public let hasVideoFeature: Bool
    public let supportsNativeVideo: Bool

    public init(
        supportsNativeSearch: Bool,
        requiresCookieVerification: Bool,
        hasEpisodesFeature: Bool,
        supportsNativeEpisodes: Bool,
        hasVideoFeature: Bool,
        supportsNativeVideo: Bool
    ) {
        self.supportsNativeSearch = supportsNativeSearch
        self.requiresCookieVerification = requiresCookieVerification
        self.hasEpisodesFeature = hasEpisodesFeature
        self.supportsNativeEpisodes = supportsNativeEpisodes
        self.hasVideoFeature = hasVideoFeature
        self.supportsNativeVideo = supportsNativeVideo
    }

    public init(manifest: SourceManifest) {
        let search = manifest.features.search
        let episodes = manifest.features.episodes
        let video = manifest.features.video
        self.init(
            supportsNativeSearch: search.supportsNativeSearch,
            requiresCookieVerification: search.requiresCookieVerification,
            hasEpisodesFeature: episodes != nil,
            supportsNativeEpisodes: episodes?.supportsNativeEpisodes ?? false,
            hasVideoFeature: video != nil,
            supportsNativeVideo: video?.supportsNativeVideo ?? false
        )
    }

    /// Short Chinese capability tags displayed on source list cells.
    public var badgeTitles: [String] {
        var tags: [String] = []
        tags.append(supportsNativeSearch ? "原生搜索" : "网页搜索")
        if requiresCookieVerification {
            tags.append("Cookie 验证")
        }
        if supportsNativeSearch {
            tags.append(supportsNativeEpisodes ? "原生选集" : "网页选集")
        }
        if supportsNativeEpisodes {
            tags.append(supportsNativeVideo ? "原生播放" : "网页观看")
        }
        return tags
    }
}

/// Summary of how an installed source module is signed.
public enum SourceSignatureMode: String, Codable, Equatable, Sendable {
    case unsigned
    case token
    case ed25519

    public var displayName: String {
        switch self {
        case .unsigned: return "未签名"
        case .token: return "发布者令牌"
        case .ed25519: return "Ed25519 数字签名"
        }
    }
}

/// Persisted index record representing one installed search source module.
public struct InstalledSourceRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: String { packageName }

    // MARK: - Basic Properties
    public let packageName: String
    public let name: String
    public let versionName: String
    public let versionCode: Int
    public let compatibleParserVersion: String
    public let description: String
    public let developer: String
    public let signatureMode: SourceSignatureMode
    public let signatureSummary: String?
    public let updateURL: URL?
    public let developerURL: URL?
    public let homepageURL: URL?
    public let remoteIconURL: URL?

    // MARK: - Capabilities & Local Files
    public let capabilities: SourceCapabilitySummary
    public let archiveFileName: String
    public let localIconFileName: String?

    // MARK: - User Management State
    public var isEnabled: Bool
    public var sortOrder: Int
    public let installedAt: Date
    public var updatedAt: Date

    public init(
        packageName: String,
        name: String,
        versionName: String,
        versionCode: Int,
        compatibleParserVersion: String,
        description: String,
        developer: String,
        signatureMode: SourceSignatureMode,
        signatureSummary: String?,
        updateURL: URL?,
        developerURL: URL?,
        homepageURL: URL?,
        remoteIconURL: URL?,
        capabilities: SourceCapabilitySummary,
        archiveFileName: String,
        localIconFileName: String?,
        isEnabled: Bool,
        sortOrder: Int,
        installedAt: Date,
        updatedAt: Date
    ) {
        self.packageName = packageName
        self.name = name
        self.versionName = versionName
        self.versionCode = versionCode
        self.compatibleParserVersion = compatibleParserVersion
        self.description = description
        self.developer = developer
        self.signatureMode = signatureMode
        self.signatureSummary = signatureSummary
        self.updateURL = updateURL
        self.developerURL = developerURL
        self.homepageURL = homepageURL
        self.remoteIconURL = remoteIconURL
        self.capabilities = capabilities
        self.archiveFileName = archiveFileName
        self.localIconFileName = localIconFileName
        self.isEnabled = isEnabled
        self.sortOrder = sortOrder
        self.installedAt = installedAt
        self.updatedAt = updatedAt
    }

    /// Whether this module's `compatibleParserVersion` matches `parserVersion`.
    public func isCompatible(
        with parserVersion: SourceSemanticVersion = BgmSourceParser.semanticVersion
    ) -> Bool {
        guard let range = SourceVersionRange(parsing: compatibleParserVersion) else {
            return false
        }
        return range.contains(parserVersion)
    }
}

/// Outcome of importing a `.zip` package into `SourceModuleStore`.
public enum SourceInstallOutcome: Equatable, Sendable {
    /// Package was newly installed.
    case installed(InstalledSourceRecord)
    /// An already-installed package with the same `packageName` was verified and upgraded.
    case updated(
        previousVersionName: String,
        previousVersionCode: Int,
        record: InstalledSourceRecord
    )

    public var record: InstalledSourceRecord {
        switch self {
        case .installed(let record):
            return record
        case .updated(_, _, let record):
            return record
        }
    }
}

/// Summary of persistent storage entries currently held for an installed source.
public struct SourceStorageUsageSummary: Equatable, Sendable {
    public let keyCount: Int
    public let cookieCount: Int
    public let hasHeadlessWebViewAuthorization: Bool

    public init(
        keyCount: Int,
        cookieCount: Int,
        hasHeadlessWebViewAuthorization: Bool = false
    ) {
        self.keyCount = keyCount
        self.cookieCount = cookieCount
        self.hasHeadlessWebViewAuthorization = hasHeadlessWebViewAuthorization
    }

    public var isEmpty: Bool {
        keyCount == 0 && cookieCount == 0 && !hasHeadlessWebViewAuthorization
    }

    public var displayText: String {
        if keyCount == 0 && cookieCount == 0 {
            return "无已存数据"
        }
        return "\(keyCount) 项键值 · \(cookieCount) 条 Cookie"
    }
}

/// Remote update descriptor parsed from the YAML document hosted at a source module's `updateUrl`.
///
/// Expected YAML schema:
/// ```yaml
/// packageName: "com.example.anime"          # Optional; must match installed packageName if present
/// versionName: "1.1.0"                      # Required
/// versionCode: 2                            # Required (Int >= 1)
/// downloadUrl: "https://.../v1.1.0.zip"     # Required (http/https URL, or relative to updateUrl)
/// compatibleParserVersion: "^1.0.0"         # Optional SemVer range pre-checked before downloading
/// sha256: "a1b2c3..."                       # Optional hex SHA-256 checksum of the target .zip file
/// changelog: |-                             # Optional release notes
///   - 修复视频接口签名
/// ```
public struct SourceRemoteUpdateManifest: Equatable, Sendable {
    public let packageName: String?
    public let versionName: String
    public let versionCode: Int
    public let downloadURL: URL
    public let compatibleParserVersion: String?
    public let sha256: String?
    public let changelog: String?

    public init(
        packageName: String?,
        versionName: String,
        versionCode: Int,
        downloadURL: URL,
        compatibleParserVersion: String? = nil,
        sha256: String? = nil,
        changelog: String? = nil
    ) {
        self.packageName = packageName
        self.versionName = versionName
        self.versionCode = versionCode
        self.downloadURL = downloadURL
        self.compatibleParserVersion = compatibleParserVersion
        self.sha256 = sha256
        self.changelog = changelog
    }

    /// Parses and validates a remote update YAML document.
    public static func parse(yamlText: String, baseUpdateURL: URL) throws -> SourceRemoteUpdateManifest {
        let rootValue: SourceValue
        do {
            rootValue = try SourceYAMLParser.parse(yamlText)
        } catch let parserErr as SourceParserError {
            throw SourceModuleError.invalidUpdateManifest(parserErr.localizedDescription)
        } catch {
            throw SourceModuleError.invalidUpdateManifest(error.localizedDescription)
        }

        guard let dict = rootValue.objectValue else {
            throw SourceModuleError.invalidUpdateManifest("更新清单根节点必须是键值映射（YAML Mapping）。")
        }

        let packageName = dict["packageName"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let versionName = dict["versionName"]?.coercedStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !versionName.isEmpty else {
            throw SourceModuleError.invalidUpdateManifest("缺少有效的 versionName 字段。")
        }

        guard let versionCode = dict["versionCode"]?.intValue, versionCode >= 1 else {
            throw SourceModuleError.invalidUpdateManifest("versionCode 必须为大于等于 1 的整数。")
        }

        guard let rawDownload = dict["downloadUrl"]?.coercedStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawDownload.isEmpty,
              let downloadURL = SourceURLResolver.resolve(rawDownload, baseURL: baseUpdateURL),
              let scheme = downloadURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw SourceModuleError.invalidUpdateManifest("缺少有效的 http(s) downloadUrl 下载链接。")
        }

        let compatibleRange: String?
        if let rawRange = dict["compatibleParserVersion"]?.coercedStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawRange.isEmpty {
            guard SourceVersionRange(parsing: rawRange) != nil else {
                throw SourceModuleError.invalidUpdateManifest("compatibleParserVersion（\(rawRange)）版本范围格式无效。")
            }
            compatibleRange = rawRange
        } else {
            compatibleRange = nil
        }

        let sha256: String?
        if let rawHash = dict["sha256"]?.coercedStringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !rawHash.isEmpty {
            let validHex = rawHash.count == 64 && rawHash.allSatisfy(\.isHexDigit)
            guard validHex else {
                throw SourceModuleError.invalidUpdateManifest("sha256 字段必须是 64 位十六进制字符串。")
            }
            sha256 = rawHash
        } else {
            sha256 = nil
        }

        let changelog: String?
        if let rawLog = dict["changelog"]?.coercedStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawLog.isEmpty {
            changelog = rawLog
        } else {
            changelog = nil
        }

        return SourceRemoteUpdateManifest(
            packageName: (packageName?.isEmpty == false) ? packageName : nil,
            versionName: versionName,
            versionCode: versionCode,
            downloadURL: downloadURL,
            compatibleParserVersion: compatibleRange,
            sha256: sha256,
            changelog: changelog
        )
    }
}

/// Result of checking `updateUrl` for an installed search source module.
public enum SourceUpdateCheckResult: Equatable, Sendable {
    case upToDate(
        installed: InstalledSourceRecord,
        remoteVersionName: String,
        remoteVersionCode: Int
    )
    case incompatibleParserVersion(
        installed: InstalledSourceRecord,
        remoteManifest: SourceRemoteUpdateManifest,
        currentParserVersion: String
    )
    case updateAvailable(
        installed: InstalledSourceRecord,
        remoteManifest: SourceRemoteUpdateManifest
    )
}
