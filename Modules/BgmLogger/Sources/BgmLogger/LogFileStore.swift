// BgmLogger
// Daily JSON-Lines local log store with automatic age and total-size retention.

import Foundation

/// Automatic retention limits applied to persisted log files.
public struct LogRetentionPolicy: Equatable, Sendable {
    /// Maximum number of calendar days to retain daily log files.
    public var maxAgeDays: Int

    /// Maximum combined size (in bytes) of all retained log files.
    public var maxTotalBytes: Int64

    public static let defaultPolicy = LogRetentionPolicy()

    public init(maxAgeDays: Int = 7, maxTotalBytes: Int64 = 5 * 1024 * 1024) {
        self.maxAgeDays = max(1, maxAgeDays)
        self.maxTotalBytes = max(64 * 1024, maxTotalBytes)
    }
}

/// Thread-safe, append-only local file store for `LogEntry` records.
///
/// Entries are persisted as daily UTF-8 JSON Lines files (`bgm-YYYY-MM-DD.jsonl`)
/// under `Library/Caches/BgmDownloader/Logs` by default.
public final class LogFileStore: @unchecked Sendable {
    public static let shared = LogFileStore()

    /// Posted on the main queue after `clearAll()` succeeds.
    public static let didClearNotification = Notification.Name("BgmLogger.LogFileStore.didClear")

    public static let defaultDirectoryURL: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("BgmDownloader/Logs", isDirectory: true)
    }()

    private static let filePrefix = "bgm-"
    private static let fileExtension = "jsonl"
    private static let retentionCheckInterval = 50

    public let directoryURL: URL
    public let retentionPolicy: LogRetentionPolicy

    private let queue = DispatchQueue(
        label: "m20.bgm.downloader.v5.logger.file-store",
        qos: .utility
    )
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var writesSinceLastPrune = 0
    private var lastWrittenDayKey: String?

    public init(
        directoryURL: URL = LogFileStore.defaultDirectoryURL,
        retentionPolicy: LogRetentionPolicy = .defaultPolicy
    ) {
        self.directoryURL = directoryURL
        self.retentionPolicy = retentionPolicy

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        self.decoder = decoder
    }

    /// Asynchronously appends `entry` to the current day's log file.
    public func append(_ entry: LogEntry) {
        queue.async { [self] in
            self.appendLocked(entry)
        }
    }

    /// Blocks until all previously enqueued writes have completed.
    public func flush() {
        queue.sync {}
    }

    /// Enforces age and disk-size retention limits immediately.
    public func pruneIfNeeded(referenceDate: Date = Date()) {
        queue.async { [self] in
            self.enforceRetentionLocked(now: referenceDate)
        }
    }

    /// Loads persisted log entries ordered newest-first.
    ///
    /// - Parameter limit: Optional maximum number of newest entries to return.
    public func loadEntries(limit: Int? = nil) -> [LogEntry] {
        queue.sync {
            let files = listLogFilesLocked()
            guard !files.isEmpty else { return [] }

            var allEntries: [LogEntry] = []
            for fileURL in files {
                guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else { continue }
                let lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
                for line in lines {
                    if let entry = try? decoder.decode(LogEntry.self, from: Data(line)) {
                        allEntries.append(entry)
                    }
                }
            }

            allEntries.sort { lhs, rhs in
                if lhs.timestamp != rhs.timestamp {
                    return lhs.timestamp > rhs.timestamp
                }
                return lhs.id.uuidString > rhs.id.uuidString
            }

            if let limit, limit > 0, allEntries.count > limit {
                return Array(allEntries.prefix(limit))
            }
            return allEntries
        }
    }

    /// Returns total disk usage in bytes across all retained log files.
    public func totalDiskBytes() -> Int64 {
        queue.sync {
            listLogFilesLocked().reduce(0) { partial, url in
                partial + fileSize(of: url)
            }
        }
    }

    /// Deletes all persisted log files.
    public func clearAll() throws {
        try queue.sync {
            let files = listLogFilesLocked()
            for fileURL in files {
                try FileManager.default.removeItem(at: fileURL)
            }
            writesSinceLastPrune = 0
            lastWrittenDayKey = nil
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.didClearNotification, object: self)
        }
    }

    /// Writes `entries` to a temporary plain-text `.log` file ready for sharing/export.
    /// Entries are exported chronologically (oldest first) for standard log reading.
    public func exportPlainTextFile(
        entries: [LogEntry],
        fileNamePrefix: String = "BgmDownloader-logs",
        now: Date = Date()
    ) throws -> URL {
        let chronological = entries.sorted { lhs, rhs in
            if lhs.timestamp != rhs.timestamp {
                return lhs.timestamp < rhs.timestamp
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        var lines: [String] = []
        lines.reserveCapacity(chronological.count + 4)
        lines.append("# BgmDownloader Logs")
        lines.append("# Exported: \(LogTimestampFormatter.shared.fullString(from: now))")
        lines.append("# Entries: \(chronological.count)")
        lines.append("")
        for entry in chronological {
            lines.append(entry.formattedLine)
        }
        let text = lines.joined(separator: "\n") + "\n"

        let stamp = LogTimestampFormatter.shared.exportFileNameStamp(from: now)
        let fileName = "\(fileNamePrefix)-\(stamp).log"
        let destinationURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(fileName, isDirectory: false)
        try Data(text.utf8).write(to: destinationURL, options: .atomic)
        return destinationURL
    }

    // MARK: - Queue-confined Helpers

    private func appendLocked(_ entry: LogEntry) {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: directoryURL.path) {
            try? fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }

        guard var payload = try? encoder.encode(entry) else { return }
        payload.append(0x0A) // '\n'

        let dayKey = LogTimestampFormatter.shared.dayKey(from: entry.timestamp)
        let fileURL = directoryURL.appendingPathComponent(
            "\(Self.filePrefix)\(dayKey).\(Self.fileExtension)",
            isDirectory: false
        )

        if !fileManager.fileExists(atPath: fileURL.path) {
            fileManager.createFile(atPath: fileURL.path, contents: nil)
        }

        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: payload)
        }

        writesSinceLastPrune += 1
        let dayChanged = (lastWrittenDayKey != nil && lastWrittenDayKey != dayKey)
        lastWrittenDayKey = dayKey

        if dayChanged || writesSinceLastPrune >= Self.retentionCheckInterval {
            writesSinceLastPrune = 0
            enforceRetentionLocked(now: entry.timestamp)
        }
    }

    private func listLogFilesLocked() -> [URL] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return urls
            .filter {
                $0.pathExtension.lowercased() == Self.fileExtension
                    && $0.lastPathComponent.hasPrefix(Self.filePrefix)
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func enforceRetentionLocked(now: Date) {
        let fileManager = FileManager.default
        var files = listLogFilesLocked()
        guard !files.isEmpty else { return }

        // 1. Remove files older than maxAgeDays.
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: now)
        let cutoffDate = calendar.date(
            byAdding: .day,
            value: -(retentionPolicy.maxAgeDays - 1),
            to: todayStart
        ) ?? todayStart

        var remaining: [URL] = []
        for fileURL in files {
            if let fileDate = dateFromFileName(fileURL.lastPathComponent) {
                if fileDate < cutoffDate {
                    try? fileManager.removeItem(at: fileURL)
                    continue
                }
            } else if let attrs = try? fileManager.attributesOfItem(atPath: fileURL.path),
                      let modDate = attrs[.modificationDate] as? Date,
                      modDate < cutoffDate {
                try? fileManager.removeItem(at: fileURL)
                continue
            }
            remaining.append(fileURL)
        }

        // 2. Enforce total disk size cap by dropping oldest files first, then trimming oldest lines if needed.
        files = remaining
        var totalSize = files.reduce(Int64(0)) { $0 + fileSize(of: $1) }

        while totalSize > retentionPolicy.maxTotalBytes, files.count > 1 {
            let oldest = files.removeFirst()
            let size = fileSize(of: oldest)
            try? fileManager.removeItem(at: oldest)
            totalSize = max(0, totalSize - size)
        }

        if totalSize > retentionPolicy.maxTotalBytes, let singleFile = files.first {
            trimOversizedFileLocked(singleFile, targetBytes: Int(retentionPolicy.maxTotalBytes * 3 / 4))
        }
    }

    private func trimOversizedFileLocked(_ fileURL: URL, targetBytes: Int) {
        guard let data = try? Data(contentsOf: fileURL), data.count > targetBytes else { return }
        let startIndex = max(0, data.count - targetBytes)
        let slice = data[startIndex...]
        // Advance past the first newline so we keep complete JSON lines only.
        let alignedSlice: Data.SubSequence
        if let firstNewline = slice.firstIndex(of: 0x0A) {
            let nextIndex = slice.index(after: firstNewline)
            alignedSlice = slice[nextIndex...]
        } else {
            alignedSlice = slice
        }
        try? Data(alignedSlice).write(to: fileURL, options: .atomic)
    }

    private func dateFromFileName(_ fileName: String) -> Date? {
        let suffix = ".\(Self.fileExtension)"
        guard fileName.hasPrefix(Self.filePrefix), fileName.hasSuffix(suffix) else { return nil }
        let start = fileName.index(fileName.startIndex, offsetBy: Self.filePrefix.count)
        let end = fileName.index(fileName.endIndex, offsetBy: -suffix.count)
        guard start < end else { return nil }
        return LogTimestampFormatter.shared.parseDayKey(String(fileName[start..<end]))
    }

    private func fileSize(of url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }
}
