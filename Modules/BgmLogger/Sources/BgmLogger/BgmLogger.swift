// BgmLogger
// Basic logging module: severity levels and console output.

import Foundation

/// Log levels, ordered by increasing severity.
public enum LogLevel: Int, Comparable {
    case debug = 0
    case info = 1
    case warning = 2
    case error = 3

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// Log prefix used in console output.
    public var prefix: String {
        switch self {
        case .debug:   return "[DEBUG]"
        case .info:    return "[INFO]"
        case .warning: return "[WARNING]"
        case .error:   return "[ERROR]"
        }
    }
}

/// Basic logger that writes messages to the console.
///
/// Usage:
/// ```swift
/// let logger = BgmLogger()
/// logger.info("App started")
/// logger.error("Request failed", error: someError)
/// ```
public struct BgmLogger {
    /// Minimum output level; messages below this level are ignored. Defaults to `.debug`.
    public var minimumLevel: LogLevel

    public init(minimumLevel: LogLevel = .debug) {
        self.minimumLevel = minimumLevel
    }

    /// Logs a debug message.
    public func debug(_ message: String,
                      file: StaticString = #filePath,
                      line: UInt = #line) {
        log(.debug, message, file: file, line: line)
    }

    /// Logs an info message.
    public func info(_ message: String,
                     file: StaticString = #filePath,
                     line: UInt = #line) {
        log(.info, message, file: file, line: line)
    }

    /// Logs a warning message.
    public func warning(_ message: String,
                        file: StaticString = #filePath,
                        line: UInt = #line) {
        log(.warning, message, file: file, line: line)
    }

    /// Logs an error message, optionally with an error object.
    public func error(_ message: String,
                      error: Error? = nil,
                      file: StaticString = #filePath,
                      line: UInt = #line) {
        var text = message
        if let error {
            text += " | \(error.localizedDescription)"
        }
        log(.error, text, file: file, line: line)
    }

    /// Logs a message at the given level; ignores messages below `minimumLevel`.
    public func log(_ level: LogLevel,
                    _ message: String,
                    file: StaticString = #filePath,
                    line: UInt = #line) {
        guard level >= minimumLevel else { return }
        let fileName = (file.description as NSString).lastPathComponent
        print("\(level.prefix) [\(fileName):\(line)] \(message)")
    }
}
