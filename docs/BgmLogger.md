# BgmLogger

## Status

Implemented and integrated across the App target and all feature modules, with
daily local persistence and an in-app log viewer accessible from Settings.

## Responsibility

Provides a 4-level (`v`, `i`, `w`, `e`) structured logging API backed by Apple
unified logging (`os.Logger`) and daily JSON Lines file persistence with
automatic age/size retention, plus an interactive UIKit log viewer.

## Structure

- `Modules/BgmLogger/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmLogger/Sources/BgmLogger/LogLevel.swift` — `v`, `i`, `w`, `e` severity enum.
- `Modules/BgmLogger/Sources/BgmLogger/LogEntry.swift` — structured log entry model and formatting.
- `Modules/BgmLogger/Sources/BgmLogger/LogFileStore.swift` — daily JSONL disk store, retention pruning, and `.log` export.
- `Modules/BgmLogger/Sources/BgmLogger/BgmLogger.swift` — `BgmLogger` facade (`v`/`i`/`w`/`e`, `os.Logger`, file persistence).
- `Modules/BgmLogger/Sources/BgmLogger/LogViewerViewController.swift` — level/module filter, keyword search, export, and clear actions.
- `Modules/BgmLogger/Sources/BgmLogger/LogEntryDetailViewController.swift` — full entry metadata and selectable text with copy/share.
- `Modules/BgmLogger/Sources/BgmLogger/LogEntryCell.swift` — log list cell.
- `Modules/BgmLogger/Tests/BgmLoggerTests/` — placeholder tests.

## Dependencies

- `BgmCore`
- Foundation / `os` / UIKit (UI components guarded with `#if canImport(UIKit)`)

## Public API

- `LogLevel` — `.verbose` (`v`), `.info` (`i`), `.warning` (`w`), `.error` (`e`), ordered by severity.
- `LogEntry` — immutable, `Codable`, `Sendable` record with timestamp, level, module, message, file, function, and line.
- `LogRetentionPolicy` — retention limits (`maxAgeDays = 7`, `maxTotalBytes = 5 MB` by default).
- `LogFileStore` — thread-safe daily `.jsonl` persistence under `Library/Caches/BgmDownloader/Logs`, automatic pruning, `loadEntries(limit:)`, `clearAll()`, and `exportPlainTextFile(entries:)`.
- `BgmLogger` — `Sendable` logger (`minimumLevel` defaults to `.verbose`):
  - `BgmLogger.module(_:)`, `BgmLogger.shared`, `BgmLogger.prepareStorage()`
  - `v(_:)`, `i(_:)`, `w(_:error:)`, `e(_:error:)` (plus `verbose`/`info`/`warning`/`error` and `log(_:_:error:)`)
- `LogViewerViewController(store:)` & `LogEntryDetailViewController(entry:)` — UIKit viewer screens opened from `BgmSettings`.

## Validation

Only syntax/file-format checks are performed by default. Building, running,
and test execution require explicit user approval.
