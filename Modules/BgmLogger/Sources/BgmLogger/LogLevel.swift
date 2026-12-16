// BgmLogger
// Log severity levels: v (verbose), i (info), w (warning), e (error).

import Foundation
#if canImport(os)
import os
#endif

/// Log severity levels ordered by increasing severity.
public enum LogLevel: Int, CaseIterable, Comparable, Codable, Hashable, Sendable {
    case verbose = 0
    case info = 1
    case warning = 2
    case error = 3

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// Lowercase single-letter tag (`v`, `i`, `w`, `e`).
    public var tag: String {
        switch self {
        case .verbose: return "v"
        case .info: return "i"
        case .warning: return "w"
        case .error: return "e"
        }
    }

    /// Uppercase single-letter badge (`V`, `I`, `W`, `E`).
    public var shortCode: String {
        switch self {
        case .verbose: return "V"
        case .info: return "I"
        case .warning: return "W"
        case .error: return "E"
        }
    }

    /// Bracketed prefix used in formatted log lines.
    public var prefix: String {
        "[\(shortCode)]"
    }

    /// Localized Chinese label for UI presentation.
    public var displayName: String {
        switch self {
        case .verbose: return "V · 详细"
        case .info: return "I · 信息"
        case .warning: return "W · 警告"
        case .error: return "E · 错误"
        }
    }

    #if canImport(os)
    /// Corresponding unified system logging type.
    public var osLogType: OSLogType {
        switch self {
        case .verbose: return .debug
        case .info: return .info
        case .warning: return .default
        case .error: return .error
        }
    }
    #endif
}
