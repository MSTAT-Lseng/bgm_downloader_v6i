// BgmImportExport
// Archive layout constants, manifest models, and import result types.

import BgmFavorite
import BgmURLRewrite
import Foundation

/// Layout constants shared by the exporter and the importer.
public enum ImportExportFormat {
    /// Format version written into the archive manifest.
    public static let currentVersion = 1
    /// Manifest file name at the archive root.
    public static let manifestFileName = "import-export.json"
    /// Directory holding the favorites payload.
    public static let favoritesDirectoryName = "favorites"
    /// Favorites payload file name (same schema as the local favorites file).
    public static let favoritesFileName = "favorites.json"
    /// Directory holding the exported search source packages.
    public static let sourcesDirectoryName = "sources"
    /// Directory holding the exported URL rewrite rules.
    public static let urlRewriteDirectoryName = "url-rewrite"
    /// URL rewrite rules payload file name.
    public static let urlRewriteFileName = "rules.json"

    /// Default archive path of the favorites payload.
    public static var defaultFavoritesPath: String {
        "\(favoritesDirectoryName)/\(favoritesFileName)"
    }

    /// Default archive path of the URL rewrite rules payload.
    public static var defaultURLRewritePath: String {
        "\(urlRewriteDirectoryName)/\(urlRewriteFileName)"
    }
}

/// Root manifest written at the top level of an exported archive.
struct ImportExportManifest: Codable, Equatable {
    let formatVersion: Int
    let moduleVersion: String
    let exportedAt: Date
    /// Archive-relative path of the favorites payload, or `nil` when nothing was exported.
    let favoritesFile: String?
    /// Exported search sources in their exported priority order.
    let sources: [ExportedSourceDescriptor]
    /// Archive-relative path of the URL rewrite rules payload, or `nil` when nothing was exported.
    let urlRewriteFile: String?

    private enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version"
        case moduleVersion = "module_version"
        case exportedAt = "exported_at"
        case favoritesFile = "favorites_file"
        case sources
        case urlRewriteFile = "url_rewrite_file"
    }

    init(
        formatVersion: Int = ImportExportFormat.currentVersion,
        moduleVersion: String = BgmImportExport.version,
        exportedAt: Date,
        favoritesFile: String?,
        sources: [ExportedSourceDescriptor],
        urlRewriteFile: String? = nil
    ) {
        self.formatVersion = formatVersion
        self.moduleVersion = moduleVersion
        self.exportedAt = exportedAt
        self.favoritesFile = favoritesFile
        self.sources = sources
        self.urlRewriteFile = urlRewriteFile
    }
}

/// Metadata of one exported search source package.
struct ExportedSourceDescriptor: Codable, Equatable {
    let packageName: String
    let name: String
    let versionName: String
    let versionCode: Int
    /// Archive-relative path of the original installed `.zip` bytes.
    let archiveFile: String
    let isEnabled: Bool
    let sortOrder: Int

    private enum CodingKeys: String, CodingKey {
        case packageName = "package_name"
        case name
        case versionName = "version_name"
        case versionCode = "version_code"
        case archiveFile = "archive_file"
        case isEnabled = "is_enabled"
        case sortOrder = "sort_order"
    }
}

/// Kind of payload detected in the file picked by the user.
public enum ImportExportPayloadKind: String, Equatable, Sendable {
    /// A full archive produced by `ImportExportService.exportArchive`.
    case fullArchive
    /// A standalone favorites file.
    case favoritesFile
    /// A standalone search source `.zip` package.
    case searchSourceArchive
    /// A standalone URL rewrite rules file.
    case urlRewriteRulesFile
}

/// Outcome of importing the URL rewrite rules section.
public enum URLRewriteImportOutcome: Equatable, Sendable {
    /// The payload contained no URL rewrite rules section.
    case notPresent
    /// The URL rewrite rules were merged into the local store.
    case imported(URLRewriteImportSummary)
    /// The URL rewrite rules section could not be imported; the local rules are unchanged.
    case failed(String)
}

/// Outcome of importing the favorites section.
public enum FavoritesImportOutcome: Equatable, Sendable {
    /// The payload contained no favorites section.
    case notPresent
    /// The favorites were merged into the local store.
    case imported(FavoriteImportSummary)
    /// The favorites section could not be imported; the local collection is unchanged.
    case failed(String)
}

/// Outcome of importing one search source package.
public enum SourceImportOutcome: Equatable, Sendable {
    /// The package was newly installed.
    case installed(name: String, versionName: String)
    /// An older installed package was upgraded after publisher pinning verification.
    case updated(name: String, previousVersionName: String, versionName: String)
    /// The installed version is the same or newer, so nothing was imported.
    case skippedUpToDate(
        name: String,
        installedVersionName: String,
        installedVersionCode: Int,
        candidateVersionName: String?,
        candidateVersionCode: Int
    )
    /// The package failed validation (including publisher pinning) and was not imported.
    case failed(name: String, message: String)

    /// Whether this outcome represents a failure.
    public var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }

    /// Display name of the affected search source.
    public var name: String {
        switch self {
        case .installed(let name, _),
             .updated(let name, _, _),
             .skippedUpToDate(let name, _, _, _, _),
             .failed(let name, _):
            return name
        }
    }
}

/// Combined result of one import operation.
public struct ImportExportResult: Equatable, Sendable {
    public let payloadKind: ImportExportPayloadKind
    public let favorites: FavoritesImportOutcome
    public let sources: [SourceImportOutcome]
    public let urlRewrite: URLRewriteImportOutcome

    public init(
        payloadKind: ImportExportPayloadKind,
        favorites: FavoritesImportOutcome,
        sources: [SourceImportOutcome],
        urlRewrite: URLRewriteImportOutcome = .notPresent
    ) {
        self.payloadKind = payloadKind
        self.favorites = favorites
        self.sources = sources
        self.urlRewrite = urlRewrite
    }

    /// Whether any section or source failed to import.
    public var hasFailures: Bool {
        if case .failed = favorites { return true }
        if case .failed = urlRewrite { return true }
        return sources.contains(where: \.isFailure)
    }

    /// Whether the import changed local favorites, installed search sources, or URL rewrite rules.
    public var didChangeContent: Bool {
        if case .imported(let summary) = favorites, !summary.isEmpty {
            return true
        }
        if case .imported(let summary) = urlRewrite, summary.didChange {
            return true
        }
        return sources.contains {
            switch $0 {
            case .installed, .updated: return true
            case .skippedUpToDate, .failed: return false
            }
        }
    }

    /// Chinese result summary shown to the user after an import.
    public var summaryMessage: String {
        var lines: [String] = []

        switch favorites {
        case .notPresent:
            break
        case .imported(let summary):
            if summary.isEmpty {
                lines.append("收藏：没有可导入的新内容")
            } else {
                var detail = "收藏：新增 \(summary.inserted) 条，覆盖 \(summary.overwritten) 条"
                if summary.keptLocal > 0 {
                    detail += "，保留本地较新的 \(summary.keptLocal) 条"
                }
                lines.append(detail)
            }
        case .failed(let message):
            lines.append("收藏导入失败：\(message)")
        }

        for source in sources {
            switch source {
            case .installed(let name, let versionName):
                lines.append("搜索源“\(name)”已导入（\(versionName)）")
            case .updated(let name, let previousVersionName, let versionName):
                lines.append("搜索源“\(name)”已从 \(previousVersionName) 更新到 \(versionName)")
            case .skippedUpToDate(let name, let installedVersionName, let installedVersionCode, _, _):
                lines.append("搜索源“\(name)”无需导入（本地 \(installedVersionName) / 版本代码 \(installedVersionCode) 已是最新）")
            case .failed(let name, let message):
                lines.append("搜索源“\(name)”导入失败：\(message)")
            }
        }

        switch urlRewrite {
        case .notPresent:
            break
        case .imported(let summary):
            if !summary.didChange && summary.skipped == 0 && summary.invalid == 0 {
                lines.append("URL 重写：没有可导入的新内容")
            } else {
                var detail = "URL 重写：新增 \(summary.inserted) 条，更新 \(summary.updated) 条"
                if summary.skipped > 0 {
                    detail += "，跳过 \(summary.skipped) 条"
                }
                if summary.invalid > 0 {
                    detail += "，无效 \(summary.invalid) 条"
                }
                lines.append(detail)
            }
        case .failed(let message):
            lines.append("URL 重写导入失败：\(message)")
        }

        if lines.isEmpty {
            lines.append("压缩包中没有可导入的内容")
        }
        return lines.joined(separator: "\n")
    }
}
