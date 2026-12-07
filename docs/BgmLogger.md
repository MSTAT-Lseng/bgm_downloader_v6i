# BgmLogger

## Status

Basic API implemented. No file persistence yet.

## Responsibility

Provides a minimal logging API: severity levels and console output. It depends only on Foundation and `BgmCore`.

## Structure

- `Modules/BgmLogger/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmLogger/Sources/BgmLogger/` — public module source.
- `Modules/BgmLogger/Tests/BgmLoggerTests/` — placeholder tests.

## Dependencies

- `BgmCore`

## Public API

- `LogLevel` — `debug`, `info`, `warning`, `error`, ordered by severity.
- `BgmLogger` — a logger with a configurable `minimumLevel` (default `.debug`).
  - `debug(_:)`, `info(_:)`, `warning(_:)`, `error(_:error:)`
  - `log(_:_:)` — generic logging method.
  - Messages below `minimumLevel` are ignored; output goes to the console via `print`.
