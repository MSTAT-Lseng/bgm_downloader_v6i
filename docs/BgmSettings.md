# BgmSettings

## Status

Basic information page implemented and connected to the settings tab.

## Responsibility

Displays the installed app version and build number, an update-check placeholder,
and an official website link.

## Structure

- `Modules/BgmSettings/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmSettings/Sources/BgmSettings/` — public module source.
- `Modules/BgmSettings/Sources/BgmSettings/SettingsViewController.swift` — native
  inset-grouped information list with Dynamic Type and VoiceOver support.
- `Modules/BgmSettings/Tests/BgmSettingsTests/` — placeholder tests.

## Dependencies

- `BgmCore`
- Foundation / UIKit

## Public API

- `SettingsViewController(officialWebsiteURL:bundle:)` — the website URL is supplied
  by the App target; the bundle defaults to `.main` and supplies
  `CFBundleShortVersionString` and `CFBundleVersion`.

## Integration

- The App target supplies `https://mstat.top/bgm_downloader/` as the official
  website. Selecting its row opens the system browser; an open failure displays
  a localized alert.
- Update checking is intentionally inactive. The service
  endpoint and update behavior remain TODO until specified; no update request or
  latest-version claim is made.

## Validation

Only syntax/file-format checks are performed by default. Building, running,
and test execution require explicit user approval.
