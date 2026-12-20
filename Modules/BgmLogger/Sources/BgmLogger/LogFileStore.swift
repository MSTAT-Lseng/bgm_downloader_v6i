// BgmLogger
// Daily JSON-Lines local log store with automatic age and total-size retention.

import Foundation

/// Automatic retention limits applied to persisted log files.
public struct LogRetentionPolicy: Equatable, Sendable {
    /// Maximum age of individual log entries, in hours.
    public var maxAgeHours: Int

    /// Maximum combined size (in bytes) of all retained log files.
    public var maxTotalBytes: Int64

    public static let defaultPolicy = LogRetentionPolicy()

    public init(maxAgeHours: Int = 24, maxTotalBytes: Int64 = 5 * 1024 * 1024) {
        self.maxAgeHours = max(1, maxAgeHours)
        self.maxTotalBytes = max(64 * 1024, maxTotalBytes)
    }
}

/// Thread-safe, append-only local file store for `LogEntry` records.
///
/// Entries are persisted as daily UTF-8 JSON Lines files (`bgm-YYYY-MM-DD.jsonl`)
/// under `Library/Caches/BgmDownloader/Logs` by default.
public final class LogFileStore: @unchecked Sendable {
    public static let shared = LogFileStore(preferences: .standard)

    /// Posted on the main queue after `clearAll()` succeeds.
    public static let didClearNotification = Notification.Name("BgmLogger.LogFileStore.didClear")

    /// Posted on the main queue after retention removes persisted entries.
    public static let didPruneNotification = Notification.Name("BgmLogger.LogFileStore.didPrune")

    public static let defaultDirectoryURL: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("BgmDownloader/Logs", isDirectory: true)
    }()

    private static let filePrefix = "bgm-"
    private static let fileExtension = "jsonl"
    private static let retentionCheckInterval = 50
    private static let retentionHoursKey = "BgmLogger.retentionHours"
    private static let loggingEnabledKey = "BgmLogger.loggingEnabled"

    public let directoryURL: URL
    public var retentionPolicy: LogRetentionPolicy {
        queue.sync { currentRetentionPolicy }
    }

    /// Whether new entries are persisted to disk.
    public var isLoggingEnabled: Bool {
        queue.sync { currentLoggingEnabled }
    }

    private let queue = DispatchQueue(
        label: "m20.bgm.downloader.v5.logger.file-store",
        qos: .utility
    )
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let preferences: UserDefaults?
    private var currentRetentionPolicy: LogRetentionPolicy
    private var currentLoggingEnabled: Bool
    private var retentionTimer: DispatchSourceTimer?
    private var writesSinceLastPrune = 0
    private var lastWrittenDayKey: String?

    public init(
        directoryURL: URL = LogFileStore.defaultDirectoryURL,
        retentionPolicy: LogRetentionPolicy = .defaultPolicy,
        preferences: UserDefaults? = nil
    ) {
        self.directoryURL = directoryURL
        self.preferences = preferences
        var policy = retentionPolicy
        if let savedHours = preferences?.integer(forKey: Self.retentionHoursKey), savedHours > 0 {
            policy.maxAgeHours = savedHours
        }
        self.currentRetentionPolicy = policy
        self.currentLoggingEnabled = preferences?.object(forKey: Self.loggingEnabledKey) as? Bool ?? true

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        self.decoder = decoder

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 60, repeating: 60)
        timer.setEventHandler { [weak self] in
            self?.enforceRetentionLocked(now: Date())
        }
        retentionTimer = timer
        timer.resume()
        pruneIfNeeded()
    }

    deinit {
        retentionTimer?.cancel()
    }

    /// Saves the hour limit and queues immediate cleanup using the updated policy.
    public func setRetentionHours(_ hours: Int) {
        queue.sync {
            currentRetentionPolicy.maxAgeHours = max(1, hours)
            preferences?.set(currentRetentionPolicy.maxAgeHours, forKey: Self.retentionHoursKey)
        }
        pruneIfNeeded()
    }

    /// Enables or disables persistence of new entries.
    ///
    /// Disabling also deletes every persisted log file, so no history survives the switch.
    public func setLoggingEnabled(_ enabled: Bool) throws {
        try queue.sync {
            currentLoggingEnabled = enabled
            preferences?.set(enabled, forKey: Self.loggingEnabledKey)
            guard !enabled else { return }
            for fileURL in listLogFilesLocked() {
                try FileManager.default.removeItem(at: fileURL)
            }
            writesSinceLastPrune = 0
            lastWrittenDayKey = nil
        }
        guard !enabled else { return }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.didClearNotification, object: self)
        }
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
            let now = Date()
            enforceRetentionLocked(now: now)
            let cutoff = retentionCutoffLocked(now: now)
            let files = listLogFilesLocked()
            guard !files.isEmpty else { return [] }

            var allEntries: [LogEntry] = []
            for fileURL in files {
                guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else { continue }
                let lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
                for line in lines {
                    if let entry = try? decoder.decode(LogEntry.self, from: Data(line)),
                       entry.timestamp >= cutoff {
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

    /// Captures immutable file data so paging is unaffected by appends or retention pruning.
    /// Only lightweight metadata is indexed; full records are decoded one page at a time.
    func makeReadSnapshot() throws -> LogReadSnapshot {
        let (files, hours) = queue.sync {
            enforceRetentionLocked(now: Date())
            return (
                listLogFilesLocked().compactMap { try? Data(contentsOf: $0, options: .mappedIfSafe) },
                currentRetentionPolicy.maxAgeHours
            )
        }
        return try LogReadSnapshot(files: files, retentionHours: hours)
    }

    /// Returns total disk usage in bytes across all retained log files.
    public func totalDiskBytes() -> Int64 {
        queue.sync {
            enforceRetentionLocked(now: Date())
            return listLogFilesLocked().reduce(0) { partial, url in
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
        let cutoff = now.addingTimeInterval(-Double(retentionPolicy.maxAgeHours) * 3600)
        let chronological = entries.filter { $0.timestamp >= cutoff }.sorted { lhs, rhs in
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
        // Concurrent exports must not overwrite a file already handed to a share sheet.
        let fileName = "\(fileNamePrefix)-\(stamp)-\(UUID().uuidString).log"
        let destinationURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(fileName, isDirectory: false)
        try Data(text.utf8).write(to: destinationURL, options: .atomic)
        return destinationURL
    }

    // MARK: - Queue-confined Helpers

    private func appendLocked(_ entry: LogEntry) {
        guard currentLoggingEnabled else { return }
        let now = Date()
        guard entry.timestamp >= retentionCutoffLocked(now: now) else { return }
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
            enforceRetentionLocked(now: now)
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

    private func retentionCutoffLocked(now: Date) -> Date {
        now.addingTimeInterval(-Double(currentRetentionPolicy.maxAgeHours) * 3600)
    }

    private struct RetentionHeader: Decodable {
        let timestamp: Date
    }

    private func enforceRetentionLocked(now: Date) {
        let fileManager = FileManager.default
        var files = listLogFilesLocked()
        guard !files.isEmpty else { return }

        // 1. Filter individual timestamps, including partially expired daily files.
        let cutoff = retentionCutoffLocked(now: now)
        var didPrune = false
        for fileURL in files {
            guard let data = try? Data(contentsOf: fileURL) else { continue }
            var retainedData = Data()
            var removedLine = false
            for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
                guard let header = try? decoder.decode(RetentionHeader.self, from: Data(line)),
                      header.timestamp >= cutoff else {
                    removedLine = true
                    continue
                }
                retainedData.append(contentsOf: line)
                retainedData.append(0x0A)
            }
            guard removedLine else { continue }
            do {
                if retainedData.isEmpty {
                    try fileManager.removeItem(at: fileURL)
                } else {
                    try retainedData.write(to: fileURL, options: .atomic)
                }
                didPrune = true
            } catch {
                // Retry on the next retention pass; do not recursively log store failures.
            }
        }

        // 2. Enforce total disk size cap by dropping oldest files first, then trimming oldest lines if needed.
        files = listLogFilesLocked()
        var totalSize = files.reduce(Int64(0)) { $0 + fileSize(of: $1) }

        while totalSize > currentRetentionPolicy.maxTotalBytes, files.count > 1 {
            let oldest = files.removeFirst()
            let size = fileSize(of: oldest)
            if (try? fileManager.removeItem(at: oldest)) != nil {
                totalSize = max(0, totalSize - size)
                didPrune = true
            }
        }

        if totalSize > currentRetentionPolicy.maxTotalBytes, let singleFile = files.first {
            trimOversizedFileLocked(singleFile, targetBytes: Int(currentRetentionPolicy.maxTotalBytes * 3 / 4))
            didPrune = didPrune || fileSize(of: singleFile) < totalSize
        }

        if didPrune {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                NotificationCenter.default.post(name: Self.didPruneNotification, object: self)
            }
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

    private func fileSize(of url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }
}

/// A query is captured with each request so changing filters cannot change an in-flight page.
struct LogEntryQuery: Sendable {
    let level: LogLevel?
    let module: String?
    let keyword: String

    func matches(_ entry: LogEntry) -> Bool {
        guard level == nil || entry.level == level,
              module == nil || entry.module == module else { return false }
        return keyword.isEmpty
            || entry.message.localizedCaseInsensitiveContains(keyword)
            || entry.module.localizedCaseInsensitiveContains(keyword)
            || entry.file.localizedCaseInsensitiveContains(keyword)
            || entry.function.localizedCaseInsensitiveContains(keyword)
    }
}

/// Immutable, memory-mapped JSONL data and a compact index shared by page requests.
/// The index preserves timestamp/UUID ordering and the complete module filter menu
/// without retaining every decoded log message in memory.
final class LogReadSnapshot: Sendable {
    struct Page: Sendable {
        let entries: [LogEntry]
        let nextOffset: Int?
    }

    private struct Header: Decodable, Sendable {
        let id: UUID
        let timestamp: Date
        let level: LogLevel
        let module: String
    }

    private struct Record: Sendable {
        let fileIndex: Int
        let range: Range<Int>
        let header: Header
    }

    private let files: [Data]
    private let records: [Record]
    private let retentionHours: Int
    let availableModules: [String]
    let totalDiskBytes: Int64
    var totalCount: Int { records.count }

    init(files: [Data], retentionHours: Int) throws {
        self.files = files
        self.retentionHours = retentionHours
        totalDiskBytes = files.reduce(0) { $0 + Int64($1.count) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        var records: [Record] = []
        var modules: Set<String> = []
        let cutoff = Date().addingTimeInterval(-Double(retentionHours) * 3600)

        for (fileIndex, data) in files.enumerated() {
            var start = data.startIndex
            func indexLine(endingAt end: Int) throws {
                try Task.checkCancellation()
                guard start < end,
                      let header = try? decoder.decode(Header.self, from: data.subdata(in: start..<end)),
                      header.timestamp >= cutoff
                else { return }
                records.append(Record(fileIndex: fileIndex, range: start..<end, header: header))
                modules.insert(header.module)
            }
            try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                for index in bytes.indices where bytes[index] == 0x0A {
                    try indexLine(endingAt: index)
                    start = index + 1
                }
            }
            try indexLine(endingAt: data.endIndex)
        }

        records.sort {
            if $0.header.timestamp != $1.header.timestamp {
                return $0.header.timestamp > $1.header.timestamp
            }
            return $0.header.id.uuidString > $1.header.id.uuidString
        }
        try Task.checkCancellation()
        self.records = records
        availableModules = modules.sorted()
    }

    func retainedCount(since cutoff: Date) -> Int {
        // Records are newest-first; binary search keeps viewer summaries inexpensive.
        var lowerBound = 0
        var upperBound = records.count
        while lowerBound < upperBound {
            let middle = lowerBound + (upperBound - lowerBound) / 2
            if records[middle].header.timestamp >= cutoff {
                lowerBound = middle + 1
            } else {
                upperBound = middle
            }
        }
        return lowerBound
    }

    func loadPage(after offset: Int = 0, limit: Int, query: LogEntryQuery) throws -> Page {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        var entries: [LogEntry] = []
        var next = offset
        let cutoff = Date().addingTimeInterval(-Double(retentionHours) * 3600)
        while next < records.count, entries.count < max(1, limit) {
            try Task.checkCancellation()
            let record = records[next]
            next += 1
            guard record.header.timestamp >= cutoff else { continue }
            guard query.level == nil || record.header.level == query.level,
                  query.module == nil || record.header.module == query.module else { continue }
            let data = files[record.fileIndex].subdata(in: record.range)
            if let entry = try? decoder.decode(LogEntry.self, from: data), query.matches(entry) {
                entries.append(entry)
            }
        }
        return Page(entries: entries, nextOffset: next < records.count ? next : nil)
    }

    func matchingEntries(query: LogEntryQuery) throws -> [LogEntry] {
        var entries: [LogEntry] = []
        var offset: Int? = 0
        while let next = offset {
            let page = try loadPage(after: next, limit: 100, query: query)
            entries.append(contentsOf: page.entries)
            offset = page.nextOffset
        }
        return entries
    }
}
