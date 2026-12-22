# BgmCore

## Status

Provides the generic `URLRewriteCenter` hook used by feature modules before outgoing
non-WebView requests.

## Responsibility

Shared foundation types and utilities used by feature modules. It contains no feature-specific business logic.

## Structure

- `Modules/BgmCore/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmCore/Sources/BgmCore/` — public module source (`BgmCore.swift`, `URLRewriting.swift`).
- `Modules/BgmCore/Tests/BgmCoreTests/` — placeholder tests.

## Dependencies

None (besides Foundation).

## Public API

- `URLRewriting` — protocol with `rewrittenURL(for url: URL) -> URL`.
- `URLRewriteCenter` — thread-safe process-wide hook (`install(_:)` and `rewrite(_:)`)
  returning the original URL when no rewriter is installed.
