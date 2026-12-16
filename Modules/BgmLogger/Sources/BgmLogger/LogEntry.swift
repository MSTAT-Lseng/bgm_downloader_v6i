// BgmLogger
// Structured log record persisted to disk and rendered in the log viewer.

import Foundation

/// Single structured log event recorded by `BgmLogger`.
public struct LogEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let level: LogLevel
    public let module: String
    public let message: String
    public let file: String
    public let function: String
    public let line: UInt

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: LogLevel,
        module: String,
        message: String,
        file: String,
        function: String,
        line: UInt
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.module = module
        self.message = message
        self.file = file
        self.function = function
        self.line = line
    }

    /// Source file name and line number, e.g. `CalendarClient.swift:63`.
    public var location: String {
        "\(file):\(line)"
    }

    /// Full local timestamp string (`yyyy-MM-dd HH:mm:ss.SSS`).
    public var formattedTimestamp: String {
        LogTimestampFormatter.shared.fullString(from: timestamp)
    }

    /// Compact local timestamp string (`MM-dd HH:mm:ss.SSS`) for list cells.
    public var compactTimestamp: String {
        LogTimestampFormatter.shared.compactString(from: timestamp)
    }

    /// Single-line textual representation suitable for plain-text export.
    public var formattedLine: String {
        let singleLineMessage = message
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n", with: " \\n ")
        return "\(formattedTimestamp) \(level.prefix) [\(module)] [\(location)] \(singleLineMessage)"
    }

    /// Multi-line representation suitable for copying or sharing a single entry.
    public var formattedDetail: String {
        """
        时间：\(formattedTimestamp)
        级别：\(level.displayName)
        模块：\(module)
        位置：\(location)
        函数：\(function)
        内容：
        \(message)
        """
    }
}

/// Thread-safe cache of `DateFormatter` instances used for log display and file naming.
final class LogTimestampFormatter: @unchecked Sendable {
    static let shared = LogTimestampFormatter()

    private let lock = NSLock()
    private let fullFormatter: DateFormatter
    private let compactFormatter: DateFormatter
    private let fileDayFormatter: DateFormatter
    private let exportFileNameFormatter: DateFormatter

    private init() {
        let posix = Locale(identifier: "en_US_POSIX")

        let full = DateFormatter()
        full.locale = posix
        full.timeZone = .current
        full.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        self.fullFormatter = full

        let compact = DateFormatter()
        compact.locale = posix
        compact.timeZone = .current
        compact.dateFormat = "MM-dd HH:mm:ss.SSS"
        self.compactFormatter = compact

        let day = DateFormatter()
        day.locale = posix
        day.timeZone = .current
        day.dateFormat = "yyyy-MM-dd"
        self.fileDayFormatter = day

        let export = DateFormatter()
        export.locale = posix
        export.timeZone = .current
        export.dateFormat = "yyyyMMdd-HHmmss"
        self.exportFileNameFormatter = export
    }

    func fullString(from date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return fullFormatter.string(from: date)
    }

    func compactString(from date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return compactFormatter.string(from: date)
    }

    func dayKey(from date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return fileDayFormatter.string(from: date)
    }

    func parseDayKey(_ text: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return fileDayFormatter.date(from: text)
    }

    func exportFileNameStamp(from date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return exportFileNameFormatter.string(from: date)
    }
}
