// BgmLogger
// Unified 4-level (v/i/w/e) logging facade backed by system logging and local file persistence.

import Foundation
#if canImport(os)
import os
#endif

/// Application logger supporting `v` (verbose), `i` (info), `w` (warning), and `e` (error) levels.
///
/// Logs are written both to the system unified logging console (`os.Logger`) and to the
/// persistent `LogFileStore` so they can be inspected and exported from Settings.
///
/// Usage:
/// ```swift
/// let logger = BgmLogger.module("BgmCalendar")
/// logger.v("Preparing calendar request")
/// logger.i("Loaded 7 broadcast days")
/// logger.w("Fallback to placeholder cover")
/// logger.e("Calendar fetch failed", error: someError)
/// ```
public struct BgmLogger: Sendable {
    /// Unified logging subsystem identifier.
    public static let subsystem = "m20.bgm.downloader.v5"

    /// Default application-level logger (`module == "App"`).
    public static let shared = BgmLogger(module: "App")

    /// Module or component tag recorded on every log entry.
    public let module: String

    /// Minimum level recorded; messages below this level are ignored. Defaults to `.verbose`.
    public var minimumLevel: LogLevel

    private let store: LogFileStore

    public init(
        module: String = "App",
        minimumLevel: LogLevel = .verbose,
        store: LogFileStore = .shared
    ) {
        let trimmed = module.trimmingCharacters(in: .whitespacesAndNewlines)
        self.module = trimmed.isEmpty ? "App" : trimmed
        self.minimumLevel = minimumLevel
        self.store = store
    }

    /// Creates a logger tagged with the given module name.
    public static func module(
        _ name: String,
        minimumLevel: LogLevel = .verbose,
        store: LogFileStore = .shared
    ) -> BgmLogger {
        BgmLogger(module: name, minimumLevel: minimumLevel, store: store)
    }

    /// Triggers asynchronous retention cleanup on the shared log store (recommended on app launch).
    public static func prepareStorage() {
        LogFileStore.shared.pruneIfNeeded()
    }

    // MARK: - Shorthand Level Methods (v / i / w / e)

    /// Logs a verbose (`v`) message.
    public func v(
        _ message: @autoclosure () -> String,
        file: StaticString = #fileID,
        function: StaticString = #function,
        line: UInt = #line
    ) {
        log(.verbose, message(), file: file, function: function, line: line)
    }

    /// Logs an info (`i`) message.
    public func i(
        _ message: @autoclosure () -> String,
        file: StaticString = #fileID,
        function: StaticString = #function,
        line: UInt = #line
    ) {
        log(.info, message(), file: file, function: function, line: line)
    }

    /// Logs a warning (`w`) message, optionally appending an `Error`.
    public func w(
        _ message: @autoclosure () -> String,
        error: Error? = nil,
        file: StaticString = #fileID,
        function: StaticString = #function,
        line: UInt = #line
    ) {
        log(.warning, message(), error: error, file: file, function: function, line: line)
    }

    /// Logs an error (`e`) message, optionally appending an `Error`.
    public func e(
        _ message: @autoclosure () -> String,
        error: Error? = nil,
        file: StaticString = #fileID,
        function: StaticString = #function,
        line: UInt = #line
    ) {
        log(.error, message(), error: error, file: file, function: function, line: line)
    }

    // MARK: - Descriptive Aliases

    public func verbose(
        _ message: @autoclosure () -> String,
        file: StaticString = #fileID,
        function: StaticString = #function,
        line: UInt = #line
    ) {
        log(.verbose, message(), file: file, function: function, line: line)
    }

    public func info(
        _ message: @autoclosure () -> String,
        file: StaticString = #fileID,
        function: StaticString = #function,
        line: UInt = #line
    ) {
        log(.info, message(), file: file, function: function, line: line)
    }

    public func warning(
        _ message: @autoclosure () -> String,
        error: Error? = nil,
        file: StaticString = #fileID,
        function: StaticString = #function,
        line: UInt = #line
    ) {
        log(.warning, message(), error: error, file: file, function: function, line: line)
    }

    public func error(
        _ message: @autoclosure () -> String,
        error: Error? = nil,
        file: StaticString = #fileID,
        function: StaticString = #function,
        line: UInt = #line
    ) {
        log(.error, message(), error: error, file: file, function: function, line: line)
    }

    // MARK: - Core Logging Entry

    /// Logs a message at `level` when `level >= minimumLevel`.
    public func log(
        _ level: LogLevel,
        _ message: @autoclosure () -> String,
        error: Error? = nil,
        file: StaticString = #fileID,
        function: StaticString = #function,
        line: UInt = #line
    ) {
        guard level >= minimumLevel else { return }

        var resolvedMessage = message()
        if let error {
            let description = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            if !description.isEmpty {
                resolvedMessage += " | \(description)"
            } else {
                resolvedMessage += " | \(String(describing: error))"
            }
        }

        let fileName = (String(describing: file) as NSString).lastPathComponent
        let functionName = String(describing: function)
        let entry = LogEntry(
            level: level,
            module: module,
            message: resolvedMessage,
            file: fileName,
            function: functionName,
            line: line
        )

        emitToSystemConsole(entry)
        store.append(entry)
    }

    private func emitToSystemConsole(_ entry: LogEntry) {
        let consoleMessage = "\(entry.level.prefix) [\(entry.module)] [\(entry.location)] \(entry.message)"
        #if canImport(os)
        let osLogger = os.Logger(subsystem: Self.subsystem, category: entry.module)
        osLogger.log(level: entry.level.osLogType, "\(consoleMessage, privacy: .public)")
        #else
        print("\(entry.formattedTimestamp) \(consoleMessage)")
        #endif
    }
}
