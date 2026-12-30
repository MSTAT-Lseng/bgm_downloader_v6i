// BgmDownload
// Public data models for download catalogs, stream resolution, and persisted task state.

import Foundation

/// A single episode item passed into the download selection sheet and enqueue API.
public struct DownloadCatalogEpisode: Equatable, Sendable {
    public let title: String
    public let playPageURL: URL

    public init(title: String, playPageURL: URL) {
        self.title = title
        self.playPageURL = playPageURL
    }
}

/// A play line containing an ordered list of episodes.
public struct DownloadCatalogLine: Equatable, Sendable {
    public let title: String
    public let episodes: [DownloadCatalogEpisode]

    public init(title: String, episodes: [DownloadCatalogEpisode]) {
        self.title = title
        self.episodes = episodes
    }
}

/// Existing download status shown next to episodes in the selection sheet.
public enum DownloadExistingEpisodeStatus: Equatable, Sendable {
    case active
    case completed

    public var displayTitle: String {
        switch self {
        case .active: return "已在队列"
        case .completed: return "已下载"
        }
    }
}

/// Resolved playable stream URL with request headers and optional per-URL cookie header provider.
public struct DownloadResolvedStream: Sendable {
    public let url: URL
    public let headers: [String: String]
    public let cookieProvider: (@Sendable (URL) -> String?)?

    public init(
        url: URL,
        headers: [String: String] = [:],
        cookieProvider: (@Sendable (URL) -> String?)? = nil
    ) {
        self.url = url
        self.headers = headers
        self.cookieProvider = cookieProvider
    }
}

/// Result returned by a `DownloadStreamResolver` for a single episode.
public enum DownloadStreamResolution: Sendable {
    case stream(DownloadResolvedStream)
    case requiresWebView
    case requiresCookieVerification
    case unresolved(String?)
}

/// Host-supplied closure resolving an episode's play page URL into a downloadable stream.
public typealias DownloadStreamResolver =
    @Sendable (_ sourcePackageName: String, _ playPageURL: URL) async throws -> DownloadStreamResolution

/// Sub-phase reported while a download task is active.
public enum DownloadActivePhase: String, Codable, Equatable, Sendable {
    case resolving
    case downloading
    case remuxing

    public var displayTitle: String {
        switch self {
        case .resolving: return "正在解析视频链接…"
        case .downloading: return "正在下载"
        case .remuxing: return "正在封装视频…"
        }
    }
}

/// Persisted lifecycle state of a download task.
public enum DownloadTaskState: Codable, Equatable, Sendable {
    case queued
    case downloading(phase: DownloadActivePhase, progress: Double, downloadedBytes: Int64, totalBytes: Int64?)
    case completed(relativeFilePath: String, fileSize: Int64, completedAt: Date)
    case failed(reason: String, failedAt: Date)

    private enum CodingKeys: String, CodingKey {
        case kind
        case phase
        case progress
        case downloadedBytes = "downloaded_bytes"
        case totalBytes = "total_bytes"
        case relativeFilePath = "relative_file_path"
        case fileSize = "file_size"
        case completedAt = "completed_at"
        case reason
        case failedAt = "failed_at"
    }

    private enum Kind: String, Codable {
        case queued
        case downloading
        case completed
        case failed
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(Kind.self, forKey: .kind)
        switch kind {
        case .queued:
            self = .queued
        case .downloading:
            let phase = try container.decode(DownloadActivePhase.self, forKey: .phase)
            let progress = try container.decode(Double.self, forKey: .progress)
            let downloadedBytes = try container.decode(Int64.self, forKey: .downloadedBytes)
            let totalBytes = try container.decodeIfPresent(Int64.self, forKey: .totalBytes)
            self = .downloading(
                phase: phase,
                progress: progress,
                downloadedBytes: downloadedBytes,
                totalBytes: totalBytes
            )
        case .completed:
            let relativeFilePath = try container.decode(String.self, forKey: .relativeFilePath)
            let fileSize = try container.decode(Int64.self, forKey: .fileSize)
            let completedAt = try container.decode(Date.self, forKey: .completedAt)
            self = .completed(
                relativeFilePath: relativeFilePath,
                fileSize: fileSize,
                completedAt: completedAt
            )
        case .failed:
            let reason = try container.decode(String.self, forKey: .reason)
            let failedAt = try container.decode(Date.self, forKey: .failedAt)
            self = .failed(reason: reason, failedAt: failedAt)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .queued:
            try container.encode(Kind.queued, forKey: .kind)
        case .downloading(let phase, let progress, let downloadedBytes, let totalBytes):
            try container.encode(Kind.downloading, forKey: .kind)
            try container.encode(phase, forKey: .phase)
            try container.encode(progress, forKey: .progress)
            try container.encode(downloadedBytes, forKey: .downloadedBytes)
            try container.encodeIfPresent(totalBytes, forKey: .totalBytes)
        case .completed(let relativeFilePath, let fileSize, let completedAt):
            try container.encode(Kind.completed, forKey: .kind)
            try container.encode(relativeFilePath, forKey: .relativeFilePath)
            try container.encode(fileSize, forKey: .fileSize)
            try container.encode(completedAt, forKey: .completedAt)
        case .failed(let reason, let failedAt):
            try container.encode(Kind.failed, forKey: .kind)
            try container.encode(reason, forKey: .reason)
            try container.encode(failedAt, forKey: .failedAt)
        }
    }

    public var category: DownloadStatusCategory {
        switch self {
        case .downloading:
            return .downloading
        case .queued:
            return .queued
        case .completed, .failed:
            return .finished
        }
    }

    public var isActive: Bool {
        if case .downloading = self { return true }
        return false
    }

    public var isQueued: Bool {
        if case .queued = self { return true }
        return false
    }

    public var isCompleted: Bool {
        if case .completed = self { return true }
        return false
    }

    public var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}

/// Top-level section categories displayed in the download management page.
public enum DownloadStatusCategory: Int, CaseIterable, Equatable, Hashable, Sendable {
    case downloading
    case queued
    case finished

    public var displayName: String {
        switch self {
        case .downloading: return "正在下载"
        case .queued: return "待下载"
        case .finished: return "已下载"
        }
    }
}

/// Filter pills displayed at the top of the download list view.
public enum DownloadFilter: Equatable, Hashable, Sendable {
    case all
    case category(DownloadStatusCategory)

    public static let allFilters: [DownloadFilter] = [
        .all,
        .category(.downloading),
        .category(.queued),
        .category(.finished),
    ]

    public var displayName: String {
        switch self {
        case .all: return "全部"
        case .category(let category): return category.displayName
        }
    }

    public func matches(_ task: DownloadTaskRecord) -> Bool {
        switch self {
        case .all:
            return true
        case .category(let category):
            return task.state.category == category
        }
    }
}

/// Persisted record describing a single video download task.
public struct DownloadTaskRecord: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let seriesTitle: String
    public let episodeTitle: String
    public let lineTitle: String
    public let sourcePackageName: String
    public let sourceName: String
    public let playPageURL: URL
    public let createdAt: Date
    public var state: DownloadTaskState

    public init(
        id: UUID = UUID(),
        seriesTitle: String,
        episodeTitle: String,
        lineTitle: String,
        sourcePackageName: String,
        sourceName: String,
        playPageURL: URL,
        createdAt: Date = Date(),
        state: DownloadTaskState = .queued
    ) {
        self.id = id
        self.seriesTitle = seriesTitle
        self.episodeTitle = episodeTitle
        self.lineTitle = lineTitle
        self.sourcePackageName = sourcePackageName
        self.sourceName = sourceName
        self.playPageURL = playPageURL
        self.createdAt = createdAt
        self.state = state
    }

    public var displayTitle: String {
        let series = seriesTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let episode = episodeTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if series.isEmpty { return episode }
        if episode.isEmpty { return series }
        return "\(series) · \(episode)"
    }

    public var sourceSubtitle: String {
        let source = sourceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let line = lineTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if source.isEmpty { return line }
        if line.isEmpty { return source }
        return "\(source) · \(line)"
    }
}
