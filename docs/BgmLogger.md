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
- `LogRetentionPolicy` — retention limits (`maxAgeHours = 24`, `maxTotalBytes = 5 MB` by default).
- `LogFileStore` — thread-safe daily `.jsonl` persistence under `Library/Caches/BgmDownloader/Logs`, automatic pruning, `loadEntries(limit:)`, `clearAll()`, and `exportPlainTextFile(entries:)`.
- `BgmLogger` — `Sendable` logger (`minimumLevel` defaults to `.verbose`):
  - `BgmLogger.module(_:)`, `BgmLogger.shared`, `BgmLogger.prepareStorage()`
  - `v(_:)`, `i(_:)`, `w(_:error:)`, `e(_:error:)` (plus `verbose`/`info`/`warning`/`error` and `log(_:_:error:)`)
- `LogViewerViewController(store:)` & `LogEntryDetailViewController(entry:)` — UIKit viewer screens opened from `BgmSettings`.

## Retention

- `LogFileStore.shared` persists the selected hour limit in `UserDefaults`; custom
  stores can opt in by passing `preferences:`. `setRetentionHours(_:)` clamps to
  at least one hour, saves the value, and queues immediate cleanup.
- Age is checked against each entry's timestamp, including entries in the same
  daily file. Expired lines are removed atomically; empty files are deleted.
  The existing total-size cap also remains in effect.
- Cleanup runs at initialization, before reads, after settings changes, every
  minute while execution is available, and after 50 writes or a day change.
  Suspended apps resume cleanup when execution continues. Read snapshots and
  exports also exclude entries that have expired since capture.
- `didPruneNotification` removes expired displayed entries after scrolling ends,
  preserving pagination offsets and in-flight exports.

## Logging Switch

- `LogFileStore.isLoggingEnabled` reports whether new entries are persisted;
  `setLoggingEnabled(_:)` persists the choice in `UserDefaults`
  (`BgmLogger.loggingEnabled`, default `true`).
- While disabled, `append(_:)` drops every entry, so no file is written and no
  history accumulates. System (`os.Logger`) output is unaffected.
- Disabling deletes all existing log files in the same call and posts
  `didClearNotification`, so an open viewer refreshes to an empty list.

## Viewer Pagination

- The viewer decodes 100 matching entries per page, newest first, and appends the
  next page when the table reaches its bottom. Concurrent page requests are gated;
  reloading logs and changing filters cancel and invalidate older requests.
- The loading footer keeps a fixed height. Pages ready during a drag or
  deceleration are buffered until scrolling ends, so row insertion does not
  interrupt native momentum or bounce. Reloading logs and changing filters discard any
  buffered page together with the previous request.
- An immutable snapshot uses memory-mapped JSONL data where supported. Initial
  loading scans lightweight metadata to preserve timestamp/UUID ordering, total
  counts, and the complete module menu; it does not retain every decoded message.
  Full entries are decoded on demand on a background task. Keyword searches may
  scan additional records to find a full page of matches.
- Search and level/module filters apply across the snapshot. Changing a filter
  restarts at the first page. The viewer has no pull-to-refresh control; opening
  it captures a new snapshot. Appends and retention pruning do not shift page offsets.
- Export collects all matching snapshot entries on a background task, including
  entries that have not been displayed yet.

## Validation

Only syntax/file-format checks are performed by default. Building, running,
and test execution require explicit user approval.
