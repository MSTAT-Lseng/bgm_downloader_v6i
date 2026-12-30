// BgmDownload
// Main-actor coordinator for persistent download queue, concurrency limits, and file management.

import BgmCore
import Foundation

/// Persisted download queue manager enforcing `PlaybackPreferences.maxConcurrentDownloads`.
@MainActor
public final class DownloadManager {
    public struct TaskProgressEvent: Sendable {
        public let id: UUID
        public let state: DownloadTaskState

        public init(id: UUID, state: DownloadTaskState) {
            self.id = id
            self.state = state
        }
    }

    public nonisolated static let didUpdateTasksNotification = Notification.Name("BgmDownload.DownloadManager.didUpdateTasks")
    public nonisolated static let didUpdateTaskProgressNotification = Notification.Name("BgmDownload.DownloadManager.didUpdateTaskProgress")
    public nonisolated static let progressEventUserInfoKey = "event"

    public nonisolated static var defaultRootDirectoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("BgmDownloader/Downloads", isDirectory: true)
    }

    public private(set) var tasks: [DownloadTaskRecord] = []

    public let rootDirectoryURL: URL
    public let filesDirectoryURL: URL
    public let tempDirectoryURL: URL
    private let tasksFileURL: URL

    private let playbackPreferences: PlaybackPreferences
    private let notificationCenter: NotificationCenter
    private let downloader = VideoStreamDownloader()
    private var defaultStreamResolver: DownloadStreamResolver?
    private var taskResolvers: [UUID: DownloadStreamResolver] = [:]
    private var activeTasks: [UUID: Task<Void, Never>] = [:]
    private var lastProgressBroadcast: [UUID: Date] = [:]
    private var preferencesObserver: NSObjectProtocol?

    public init(
        rootDirectoryURL: URL = DownloadManager.defaultRootDirectoryURL,
        playbackPreferences: PlaybackPreferences = .shared,
        notificationCenter: NotificationCenter = .default,
        streamResolver: DownloadStreamResolver? = nil
    ) {
        self.rootDirectoryURL = rootDirectoryURL
        self.filesDirectoryURL = rootDirectoryURL.appendingPathComponent("Files", isDirectory: true)
        self.tempDirectoryURL = rootDirectoryURL.appendingPathComponent("Temp", isDirectory: true)
        self.tasksFileURL = rootDirectoryURL.appendingPathComponent("tasks.json", isDirectory: false)
        self.playbackPreferences = playbackPreferences
        self.notificationCenter = notificationCenter
        self.defaultStreamResolver = streamResolver

        prepareStorageDirectories()
        loadAndRecoverTasks()

        preferencesObserver = notificationCenter.addObserver(
            forName: PlaybackPreferences.didChangeNotification,
            object: playbackPreferences,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleNextTasksIfNeeded()
            }
        }
    }

    deinit {
        if let preferencesObserver {
            notificationCenter.removeObserver(preferencesObserver)
        }
        activeTasks.values.forEach { $0.cancel() }
    }

    /// Installs or replaces the default stream resolver used for queued and retried tasks.
    public func setStreamResolver(_ resolver: DownloadStreamResolver?) {
        defaultStreamResolver = resolver
    }

    /// Returns the existing download status for an episode identified by `(sourcePackageName, playPageURL)`.
    public func existingStatus(sourcePackageName: String, playPageURL: URL) -> DownloadExistingEpisodeStatus? {
        guard let record = tasks.first(where: {
            $0.sourcePackageName == sourcePackageName && $0.playPageURL == playPageURL
        }) else {
            return nil
        }
        switch record.state {
        case .queued, .downloading:
            return .active
        case .completed:
            return localFileURL(for: record) != nil ? .completed : nil
        case .failed:
            return nil
        }
    }

    /// Enqueues a batch of selected episodes, skipping duplicates that are active or already completed.
    public func enqueueBatch(
        seriesTitle: String,
        sourcePackageName: String,
        sourceName: String,
        lineTitle: String,
        episodes: [DownloadCatalogEpisode],
        preferredResolver: DownloadStreamResolver? = nil
    ) {
        var didMutate = false
        let now = Date()

        for episode in episodes {
            if let existingIndex = tasks.firstIndex(where: {
                $0.sourcePackageName == sourcePackageName && $0.playPageURL == episode.playPageURL
            }) {
                let existing = tasks[existingIndex]
                switch existing.state {
                case .queued, .downloading:
                    continue
                case .completed:
                    if localFileURL(for: existing) != nil {
                        continue
                    }
                    // Local file vanished; retry cleanly.
                    tasks[existingIndex].state = .queued
                    if let preferredResolver {
                        taskResolvers[existing.id] = preferredResolver
                    }
                    didMutate = true
                case .failed:
                    tasks[existingIndex].state = .queued
                    if let preferredResolver {
                        taskResolvers[existing.id] = preferredResolver
                    }
                    didMutate = true
                }
            } else {
                let record = DownloadTaskRecord(
                    seriesTitle: seriesTitle,
                    episodeTitle: episode.title,
                    lineTitle: lineTitle,
                    sourcePackageName: sourcePackageName,
                    sourceName: sourceName,
                    playPageURL: episode.playPageURL,
                    createdAt: now,
                    state: .queued
                )
                tasks.append(record)
                if let preferredResolver {
                    taskResolvers[record.id] = preferredResolver
                }
                didMutate = true
            }
        }

        if didMutate {
            persistTasks()
            postTasksUpdated()
        }
        scheduleNextTasksIfNeeded()
    }

    /// Cancels an active or queued task and removes its record and temporary files.
    public func cancelTask(id: UUID) {
        removeTask(id: id)
    }

    /// Resets a failed task back into the queued state and pumps the scheduler.
    public func retryTask(id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }),
              tasks[index].state.isFailed else {
            return
        }
        tasks[index].state = .queued
        persistTasks()
        postTasksUpdated()
        scheduleNextTasksIfNeeded()
    }

    /// Cancels (if active), deletes local files, and removes a task record permanently.
    public func removeTask(id: UUID) {
        activeTasks.removeValue(forKey: id)?.cancel()
        taskResolvers.removeValue(forKey: id)
        lastProgressBroadcast.removeValue(forKey: id)

        if let index = tasks.firstIndex(where: { $0.id == id }) {
            let record = tasks.remove(at: index)
            if case .completed(let relativePath, _, _) = record.state {
                let fileURL = filesDirectoryURL.appendingPathComponent(relativePath, isDirectory: false)
                try? FileManager.default.removeItem(at: fileURL)
            }
            let tempDir = tempDirectoryURL.appendingPathComponent(id.uuidString, isDirectory: true)
            try? FileManager.default.removeItem(at: tempDir)
            persistTasks()
            postTasksUpdated()
            scheduleNextTasksIfNeeded()
        }
    }

    /// Resolves the on-disk local video URL for a completed task, or `nil` if missing.
    public func localFileURL(for task: DownloadTaskRecord) -> URL? {
        guard case .completed(let relativePath, _, _) = task.state else {
            return nil
        }
        let url = filesDirectoryURL.appendingPathComponent(relativePath, isDirectory: false)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - Scheduling

    private func scheduleNextTasksIfNeeded() {
        let maxConcurrent = playbackPreferences.maxConcurrentDownloads.rawValue
        while activeTasks.count < maxConcurrent {
            guard let nextIndex = tasks.firstIndex(where: { $0.state.isQueued }) else {
                break
            }
            let record = tasks[nextIndex]
            guard activeTasks[record.id] == nil else { break }

            tasks[nextIndex].state = .downloading(
                phase: .resolving,
                progress: 0,
                downloadedBytes: 0,
                totalBytes: nil
            )
            persistTasks()
            postTasksUpdated()
            startWorker(for: record)
        }
    }

    private func startWorker(for record: DownloadTaskRecord) {
        let taskID = record.id
        let resolver = taskResolvers[taskID] ?? defaultStreamResolver
        let destinationDir = filesDirectoryURL
        let taskTempDir = tempDirectoryURL.appendingPathComponent(taskID.uuidString, isDirectory: true)
        let downloaderRef = downloader

        activeTasks[taskID] = Task { @MainActor [weak self] in
            defer {
                try? FileManager.default.removeItem(at: taskTempDir)
            }

            guard let self else { return }
            guard let resolver else {
                self.finishTaskWithFailure(id: taskID, reason: DownloadError.resolverNotConfigured.localizedDescription)
                return
            }

            do {
                let resolution = try await resolver(record.sourcePackageName, record.playPageURL)
                try Task.checkCancellation()
                guard self.activeTasks[taskID] != nil else { return }

                switch resolution {
                case .stream(let resolvedStream):
                    guard let scheme = resolvedStream.url.scheme?.lowercased(),
                          ["http", "https"].contains(scheme) else {
                        self.finishTaskWithFailure(id: taskID, reason: "不支持的视频链接协议")
                        return
                    }

                    self.updateTaskState(
                        id: taskID,
                        state: .downloading(phase: .downloading, progress: 0, downloadedBytes: 0, totalBytes: nil),
                        forceBroadcast: true
                    )

                    let output = try await downloaderRef.download(
                        stream: resolvedStream,
                        destinationDirectory: destinationDir,
                        tempDirectory: taskTempDir,
                        baseFileName: taskID.uuidString
                    ) { [weak self] progress in
                        Task { @MainActor [weak self] in
                            self?.handleProgress(id: taskID, update: progress)
                        }
                    }

                    try Task.checkCancellation()
                    guard self.activeTasks[taskID] != nil else {
                        try? FileManager.default.removeItem(at: output.fileURL)
                        return
                    }

                    self.finishTaskWithSuccess(
                        id: taskID,
                        relativeFilePath: output.fileURL.lastPathComponent,
                        fileSize: output.fileSize
                    )

                case .requiresWebView:
                    self.finishTaskWithFailure(id: taskID, reason: "该视频需要前往网页观看")

                case .requiresCookieVerification:
                    self.finishTaskWithFailure(id: taskID, reason: "需要完成搜索源安全验证")

                case .unresolved(let message):
                    let trimmed = message?.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.finishTaskWithFailure(
                        id: taskID,
                        reason: (trimmed?.isEmpty == false ? trimmed! : "未解析到视频链接")
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.activeTasks[taskID] != nil else { return }
                BgmDownload.logger.e("Download task \(taskID) failed", error: error)
                self.finishTaskWithFailure(id: taskID, reason: error.localizedDescription)
            }
        }
    }

    private func handleProgress(id: UUID, update: VideoDownloadProgress) {
        guard activeTasks[id] != nil else { return }
        let newState = DownloadTaskState.downloading(
            phase: update.phase,
            progress: min(1.0, max(0.0, update.progress)),
            downloadedBytes: update.downloadedBytes,
            totalBytes: update.totalBytes
        )
        let force = update.phase == .remuxing || update.progress >= 1.0
        updateTaskState(id: id, state: newState, forceBroadcast: force)
    }

    private func updateTaskState(id: UUID, state: DownloadTaskState, forceBroadcast: Bool) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        let previousPhase: DownloadActivePhase?
        if case .downloading(let phase, _, _, _) = tasks[index].state {
            previousPhase = phase
        } else {
            previousPhase = nil
        }
        tasks[index].state = state

        let now = Date()
        let last = lastProgressBroadcast[id] ?? .distantPast
        let phaseChanged: Bool
        if case .downloading(let newPhase, _, _, _) = state {
            phaseChanged = previousPhase != newPhase
        } else {
            phaseChanged = true
        }

        if forceBroadcast || phaseChanged || now.timeIntervalSince(last) >= 0.15 {
            lastProgressBroadcast[id] = now
            notificationCenter.post(
                name: Self.didUpdateTaskProgressNotification,
                object: self,
                userInfo: [Self.progressEventUserInfoKey: TaskProgressEvent(id: id, state: state)]
            )
        }
    }

    private func finishTaskWithSuccess(id: UUID, relativeFilePath: String, fileSize: Int64) {
        activeTasks.removeValue(forKey: id)
        taskResolvers.removeValue(forKey: id)
        lastProgressBroadcast.removeValue(forKey: id)

        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].state = .completed(
            relativeFilePath: relativeFilePath,
            fileSize: fileSize,
            completedAt: Date()
        )
        BgmDownload.logger.i("Completed download task \(id) (\(relativeFilePath), \(fileSize) bytes)")
        persistTasks()
        postTasksUpdated()
        scheduleNextTasksIfNeeded()
    }

    private func finishTaskWithFailure(id: UUID, reason: String) {
        activeTasks.removeValue(forKey: id)
        taskResolvers.removeValue(forKey: id)
        lastProgressBroadcast.removeValue(forKey: id)

        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].state = .failed(reason: reason, failedAt: Date())
        BgmDownload.logger.w("Failed download task \(id): \(reason)")
        persistTasks()
        postTasksUpdated()
        scheduleNextTasksIfNeeded()
    }

    // MARK: - Persistence

    private func prepareStorageDirectories() {
        let fm = FileManager.default
        for dir in [rootDirectoryURL, filesDirectoryURL, tempDirectoryURL] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutableURL = dir
            try? mutableURL.setResourceValues(values)
        }
        // Remove stale temp directories from previous app launches.
        if let contents = try? fm.contentsOfDirectory(at: tempDirectoryURL, includingPropertiesForKeys: nil) {
            for item in contents {
                try? fm.removeItem(at: item)
            }
        }
    }

    private func loadAndRecoverTasks() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: tasksFileURL.path) else {
            tasks = []
            return
        }

        do {
            let data = try Data(contentsOf: tasksFileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var loaded = try decoder.decode([DownloadTaskRecord].self, from: data)
            var didModify = false
            let now = Date()

            for index in loaded.indices {
                switch loaded[index].state {
                case .queued, .downloading:
                    loaded[index].state = .failed(
                        reason: "应用退出导致下载中断，点击重试可继续下载",
                        failedAt: now
                    )
                    didModify = true
                case .completed(let relativePath, _, _):
                    let fileURL = filesDirectoryURL.appendingPathComponent(relativePath, isDirectory: false)
                    if !fm.fileExists(atPath: fileURL.path) {
                        loaded[index].state = .failed(
                            reason: "本地视频文件不存在",
                            failedAt: now
                        )
                        didModify = true
                    }
                case .failed:
                    break
                }
            }

            tasks = loaded
            if didModify {
                persistTasks()
            }
        } catch {
            BgmDownload.logger.e("Failed to load download tasks manifest", error: error)
            tasks = []
        }
    }

    private func persistTasks() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(tasks)
            try FileManager.default.createDirectory(at: rootDirectoryURL, withIntermediateDirectories: true)
            try data.write(to: tasksFileURL, options: .atomic)
        } catch {
            BgmDownload.logger.e("Failed to persist download tasks manifest", error: error)
        }
    }

    private func postTasksUpdated() {
        notificationCenter.post(name: Self.didUpdateTasksNotification, object: self)
    }
}
