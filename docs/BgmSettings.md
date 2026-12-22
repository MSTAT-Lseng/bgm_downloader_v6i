# BgmSettings

## Status

Basic information page implemented and connected to the settings tab. Manual
app-update checking is implemented against the published manifest endpoint, and
an opt-in launch-time check is available through the `杂项` group.

## Responsibility

Displays the installed app version and build number, a manual "检查更新" row,
an official website link, an import/export group, a `杂项` group holding the
"URL 重写" entry, "自动检查更新" switch, and "清理 WebView 缓存" action, and a Logs group to view/export application logs and
configure their maximum age in hours. A switch at the top of the Logs group turns
logging on or off.

## Structure

- `Modules/BgmSettings/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmSettings/Sources/BgmSettings/` — public module source.
  - `Modules/BgmSettings/Sources/BgmSettings/SettingsViewController.swift` — native
    inset-grouped information list with Dynamic Type and VoiceOver support, including
    the optional import/export group.
  - `Modules/BgmSettings/Sources/BgmSettings/AppUpdateManifest.swift` — `AppVersion`,
    the `AppUpdateManifest` JSON model, and `compareAppUpdate(manifest:currentVersion:currentBuild:)`.
  - `Modules/BgmSettings/Sources/BgmSettings/AppUpdateClient.swift` — `AppUpdateClient`
    (manifest fetch) and `AppUpdateError`.
  - `Modules/BgmSettings/Sources/BgmSettings/AppUpdatePreferences.swift` — `AppUpdatePreferences`,
    the `UserDefaults`-backed "自动检查更新" flag (`BgmSettings.autoCheckUpdate`, default `true`).
  - `Modules/BgmSettings/Sources/BgmSettings/AppUpdateAlert.swift` — `AppUpdateAlert`, the shared
    alert builders used by both the manual and the launch-time check.
  - `Modules/BgmSettings/Sources/BgmSettings/AppUpdateAutoChecker.swift` — `AppUpdateAutoChecker`,
    the launch-time check.
- `Modules/BgmSettings/Tests/BgmSettingsTests/` — placeholder tests.
- `ServerConfig/app-update.json.example` — sample remote manifest published on the update server.

## Dependencies

- `BgmCore`
- `BgmLogger`
- Foundation / UIKit

## Public API

- `SettingsViewController(officialWebsiteURL:bundle:logStore:importExportActions:)` — the website URL
  is supplied by the App target; the bundle defaults to `.main` and supplies
  `CFBundleShortVersionString` and `CFBundleVersion`; `logStore` defaults to
  `LogFileStore.shared` and backs the pushed `LogViewerViewController`.
- `SettingsViewController(officialWebsiteURL:bundle:logStore:importExportActions:miscActions:updateClient:updatePreferences:)` —
  `updateClient` defaults to `AppUpdateClient()`, which points at
  `AppUpdateClient.defaultManifestURL`; `updatePreferences` defaults to `AppUpdatePreferences.shared`.
- `SettingsViewController.MiscActions` — optional `onOpenURLRewrite` and `onClearWebViewCache`
  closures supplied by the App target. Each row (`URL 重写`, `清理 WebView 缓存`) is omitted when
  its corresponding closure is `nil`; the `杂项` group itself disappears only when it has no visible
  rows.
- `AppUpdateClient(manifestURL:session:userAgent:maxManifestBytes:)` and
  `checkForUpdate(currentVersion:currentBuild:) -> AppUpdateCheckResult`.
- `AppUpdateManifest`, `AppVersion`, `AppUpdateCheckResult`, `AppUpdateError`.
- `AppUpdatePreferences(defaults:)` with `isAutoCheckEnabled` / `setAutoCheckEnabled(_:)`.
- `AppUpdateAutoChecker(preferences:client:bundle:)` and
  `checkOnLaunch(presenter:) -> Task<Void, Never>?`, which returns `nil` when the switch is off.
- `SettingsViewController.ImportExportActions` — `onExport` / `onImport` closures supplied by
  the App target. The group is omitted entirely when no actions are provided, so this module
  keeps its existing dependency set.

## Integration

- The App target supplies `https://mstat.top/bgm_downloader/` as the official
  website. Selecting its row opens the system browser; an open failure displays
  a localized alert.
- Tapping "检查更新" requests
  the manifest, shows "正在检查…" on the row while the request is in flight (the row is
  not selectable during that time), and then presents an alert. Up to date shows
  "已是最新版本"; a newer build shows the changelog plus "稍后" / "立即更新", where
  "立即更新" opens `downloadURL` in the system browser. Failures show "检查更新失败"
  with the error description. An update is reported when the remote `version` is newer,
  or when the versions are equal and the remote `build` is greater than the installed one.
- The `杂项` group holds the "自动检查更新" switch (default on) and optional "URL 重写" and
  "清理 WebView 缓存" rows. Tapping "清理 WebView 缓存" presents a confirmation action sheet and
  invokes `onClearWebViewCache` (wired to `SourceWebViewDataStore.shared.clearAllData()`). While
  the auto-check switch is on, the app checks once on every launch: `SceneDelegate` calls
  `AppUpdateAutoChecker.checkOnLaunch(presenter:)` with the root view controller. Only a newer
  build is surfaced, using the same "发现新版本" alert as the manual check; an up-to-date
  result, a failure, and a missing presenter all stay silent. Nothing runs at launch while
  the switch is off.
- The endpoint is `https://mstat.top/bgm_downloader/update_v6/ios.json`
  (`AppUpdateClient.defaultManifestURL`), served from
  `/var/www/html/bgm_downloader/update_v6/ios.json` on the `mstat.top` host.

## Update manifest

`ServerConfig/app-update.json.example` is the sample file published on the remote server as
`bgm_downloader/update_v6/ios.json`. It must be served over HTTP(S) and is parsed
with `JSONDecoder`:

| Field | Required | Notes |
| --- | --- | --- |
| `version` | yes | `major[.minor[.patch]]`, optional `v` prefix |
| `build` | no | Integer build number; compared only when `version` matches |
| `releaseNotes` | no | Free-form changelog text shown in the alert |
| `downloadURL` | yes | `http`/`https` link opened when the user accepts the update |

Unknown fields are ignored. An invalid `version` or a non-HTTP(S) `downloadURL`
rejects the whole manifest. Responses larger than 64 KB are rejected.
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
