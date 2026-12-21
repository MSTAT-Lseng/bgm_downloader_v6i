# BgmSettings

## Status

Basic information page implemented and connected to the settings tab.

## Responsibility

Displays the installed app version and build number, an update-check placeholder,
an official website link, an import/export group, and a Logs group to view/export
application logs and configure their maximum age in hours. A switch at the top of
the Logs group turns logging on or off.

## Structure

- `Modules/BgmSettings/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmSettings/Sources/BgmSettings/` — public module source.
  - `Modules/BgmSettings/Sources/BgmSettings/SettingsViewController.swift` — native
    inset-grouped information list with Dynamic Type and VoiceOver support, including
    the optional import/export group.
- `Modules/BgmSettings/Tests/BgmSettingsTests/` — placeholder tests.

## Dependencies

- `BgmCore`
- `BgmLogger`
- Foundation / UIKit

## Public API

- `SettingsViewController(officialWebsiteURL:bundle:logStore:importExportActions:)` — the website URL
  is supplied by the App target; the bundle defaults to `.main` and supplies
  `CFBundleShortVersionString` and `CFBundleVersion`; `logStore` defaults to
  `LogFileStore.shared` and backs the pushed `LogViewerViewController`.
- `SettingsViewController.ImportExportActions` — `onExport` / `onImport` closures supplied by
  the App target. The group is omitted entirely when no actions are provided, so this module
  keeps its existing dependency set.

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
- The "启用日志" row holds a switch. Turning it off deletes every existing log
  file, blocks the "查看日志" row from selection, and disables the retention
  stepper until logging is turned back on. Turning it on restores both rows.
- The "导入导出" group holds "导出数据" and "导入数据" rows. Both delegate to the App
  target; see [BgmImportExport.md](BgmImportExport.md) for the archive format and rules.

## Validation

Only syntax/file-format checks are performed by default. Building, running,
and test execution require explicit user approval.
