# BgmSettings

## Status

Basic information page implemented and connected to the settings tab.

## Responsibility

Displays the installed app version and build number, an update-check placeholder,
an official website link, and a Logs group to view/export application logs and
configure their maximum age in hours.

## Structure

- `Modules/BgmSettings/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmSettings/Sources/BgmSettings/` — public module source.
- `Modules/BgmSettings/Sources/BgmSettings/SettingsViewController.swift` — native
  inset-grouped information list with Dynamic Type and VoiceOver support.
- `Modules/BgmSettings/Tests/BgmSettingsTests/` — placeholder tests.

## Dependencies

- `BgmCore`
- `BgmLogger`
- Foundation / UIKit

## Public API

- `SettingsViewController(officialWebsiteURL:bundle:logStore:)` — the website URL
  is supplied by the App target; the bundle defaults to `.main` and supplies
  `CFBundleShortVersionString` and `CFBundleVersion`; `logStore` defaults to
  `LogFileStore.shared` and backs the pushed `LogViewerViewController`.

## Integration

- The App target supplies `https://mstat.top/bgm_downloader/` as the official
  website. Selecting its row opens the system browser; an open failure displays
  a localized alert.
- Update checking is intentionally inactive. The service
  endpoint and update behavior remain TODO until specified; no update request or
  latest-version claim is made.
- Below the log viewer entry, the retention row displays a label naming the hour
  unit and a minus / number / plus control. Each tap changes the limit by one hour (minimum one),
  saves it through the injected log store, and triggers expiration cleanup.
  The default is 24 hours; previously saved user preferences remain in effect.

## Validation

Only syntax/file-format checks are performed by default. Building, running,
and test execution require explicit user approval.
