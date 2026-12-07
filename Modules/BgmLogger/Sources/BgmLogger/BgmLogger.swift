// BgmLogger
// 基础日志模块：提供日志级别与控制台输出。

import Foundation

/// 日志级别，按严重程度递增排列。
public enum LogLevel: Int, Comparable {
    case debug = 0
    case info = 1
    case warning = 2
    case error = 3

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// 日志前缀，用于控制台输出。
    public var prefix: String {
        switch self {
        case .debug:   return "[DEBUG]"
        case .info:    return "[INFO]"
        case .warning: return "[WARNING]"
        case .error:   return "[ERROR]"
        }
    }
}

/// 基础日志器，将消息输出到控制台。
///
/// 用法：
/// ```swift
/// let logger = BgmLogger()
/// logger.info("应用启动")
/// logger.error("请求失败", error: someError)
/// ```
public struct BgmLogger {
    /// 最低输出级别，低于该级别的消息将被忽略。默认为 `.debug`。
    public var minimumLevel: LogLevel

    public init(minimumLevel: LogLevel = .debug) {
        self.minimumLevel = minimumLevel
    }

    /// 输出调试日志。
    public func debug(_ message: String,
                      file: StaticString = #filePath,
                      line: UInt = #line) {
        log(.debug, message, file: file, line: line)
    }

    /// 输出信息日志。
    public func info(_ message: String,
                     file: StaticString = #filePath,
                     line: UInt = #line) {
        log(.info, message, file: file, line: line)
    }

    /// 输出警告日志。
    public func warning(_ message: String,
                        file: StaticString = #filePath,
                        line: UInt = #line) {
        log(.warning, message, file: file, line: line)
    }

    /// 输出错误日志，可附带错误对象。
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

    /// 按级别输出日志；低于 `minimumLevel` 时忽略。
    public func log(_ level: LogLevel,
                    _ message: String,
                    file: StaticString = #filePath,
                    line: UInt = #line) {
        guard level >= minimumLevel else { return }
        let fileName = (file.description as NSString).lastPathComponent
        print("\(level.prefix) [\(fileName):\(line)] \(message)")
    }
}
