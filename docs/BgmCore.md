# BgmCore

## Status

Provides the generic `URLRewriteCenter` hook used by feature modules before outgoing
non-WebView requests.

## Responsibility

Shared foundation types and utilities used by feature modules. It contains no feature-specific business logic.

## Structure

- `Modules/BgmCore/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmCore/Sources/BgmCore/` — public module source (`BgmCore.swift`, `URLRewriting.swift`, `PlaybackPreferences.swift`).
- `Modules/BgmCore/Tests/BgmCoreTests/` — unit tests for `PlaybackPreferences`.

## Dependencies

None (besides Foundation).

## Public API

- `URLRewriting` — protocol with `rewrittenURL(for url: URL) -> URL`.
- `URLRewriteCenter` — thread-safe process-wide hook (`install(_:)` and `rewrite(_:)`)
  returning the original URL when no rewriter is installed.
- `LongPressPlaybackRate` — selectable temporary long-press speeds (`x1_5`, `x2`, `x3`; default `.x2`).
- `DoubleTapSeekDuration` — selectable double-tap seek durations (`seconds10`, `seconds20`, `seconds30`, `seconds45`, `seconds90`; default `.seconds10`).
- `ConcurrentDownloadLimit` — selectable max concurrent video downloads (`one`, `three`, `five`; default `.three`).
- `PlaybackPreferences` — `UserDefaults`-backed store (`shared`, `didChangeNotification`,
  `longPressPlaybackRate` / `setLongPressPlaybackRate(_:)`,
  `doubleTapSeekDuration` / `setDoubleTapSeekDuration(_:)`,
  `maxConcurrentDownloads` / `setMaxConcurrentDownloads(_:)`).
