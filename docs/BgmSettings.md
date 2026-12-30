# BgmSettings

## Status

Basic information page implemented and connected to the settings tab. Manual
app-update checking is implemented against the published manifest endpoint, and
launch-time app and source module checks are available through the `更新` group.

## Responsibility

Displays the installed app version and build number and an official website link.
The `更新` group follows the optional `导入导出` group and lists "检查更新",
"自动检查更新", and "检查模块更新" in that order. The `播放与下载` group follows `更新`
and provides pop-up menus for "长按播放倍速" (1.5 / 2 / 3 倍), "双击快进时长"
(10 / 20 / 30 / 45 / 90 秒), and "同时下载视频数" (1 / 3 / 5 个), persisted via
`BgmCore.PlaybackPreferences`.
The `杂项` group contains the optional "URL 重写" and "清理 WebView 缓存" actions.
The Logs group lets users enable logging, view and export logs, and configure their
maximum age in hours.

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
    the `UserDefaults`-backed "自动检查更新" and "检查模块更新" flags (`BgmSettings.autoCheckUpdate` and
    `BgmSettings.checkModuleUpdates`, both default `true`).
  - `Modules/BgmSettings/Sources/BgmSettings/AppUpdateAlert.swift` — `AppUpdateAlert`, the shared
    alert builders used by both the manual and the launch-time check.
  - `Modules/BgmSettings/Sources/BgmSettings/AppUpdateAutoChecker.swift` — `AppUpdateAutoChecker`,
    the launch-time check.
  - `Modules/BgmSettings/Sources/BgmSettings/OpenSourceLicensesViewController.swift` — the pushed
    "开源许可证" page listing the app's own license and the third-party project licenses, plus
    the pushed full-text page.
  - `Modules/BgmSettings/Sources/BgmSettings/Resources/` — bundled license texts declared as
    `.process("Resources")` in `Package.swift` and read through `Bundle.module`:
    `GPLv3.txt` (this app), `LGPLv2.1.txt` (FSPlayer), `SwiftSoup-MIT.txt`, `ZIPFoundation-MIT.txt`,
    and the licenses of the components FSPlayer links statically.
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
- `SettingsViewController(officialWebsiteURL:bundle:logStore:importExportActions:miscActions:updateClient:updatePreferences:playbackPreferences:)` —
  `updateClient` defaults to `AppUpdateClient()`, which points at
  `AppUpdateClient.defaultManifestURL`; `updatePreferences` defaults to `AppUpdatePreferences.shared`;
  `playbackPreferences` defaults to `PlaybackPreferences.shared`.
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
- Both "自动检查更新" and "检查模块更新" default to on. When "自动检查更新" is on,
  the app checks once on every launch. `SceneDelegate` calls
  `AppUpdateAutoChecker.checkOnLaunch(presenter:)` with the root view controller. Only a newer
  build is surfaced, using the same "发现新版本" alert as the manual check; an up-to-date
  result, a failure, and a missing presenter all stay silent. Turning the switch off
  skips the app update check at launch.
- Tapping "清理 WebView 缓存" presents a confirmation action sheet and invokes
  `onClearWebViewCache` (wired to `SourceWebViewDataStore.shared.clearAllData()`).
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
- The "开源" group follows the Logs group and holds "前往 GitHub 主页", which opens
  `https://github.com/MSTAT-Lseng/bgm_downloader_v6i` in the system browser, and
  "开源许可证", which pushes a read-only page. The page lists the app's own GPLv3 license
  plus the licenses of the pinned third-party projects: FSPlayer (LGPL-2.1-or-later),
  SwiftSoup (MIT), and ZIPFoundation (MIT). Each row pushes a read-only, scrollable page with
  the full license text bundled under `Resources`. The bundled texts are verbatim copies of
  the repository `LICENSE` and of the license files shipped by the pinned dependency versions
  (`FSPlayer 1.1.5`, `SwiftSoup 2.15.0`, `ZIPFoundation 0.9.19`); update them together
  with those pins. A missing resource shows "未找到许可证全文。" instead of an empty page.
- A third group, "FSPlayer 静态链接的组件", lists the libraries compiled into the
  `FSPlayer 1.1.5` binary, each with its own bundled license text: FFmpeg 8.1.2
  (LGPL-2.1-or-later), OpenSSL 3.5.9 (Apache-2.0), libopus 1.6.1 (BSD-3-Clause), dav1d 1.5.4
  (BSD-2-Clause), libsmb2 6.2 (LGPL-2.1-or-later), libbluray 1.5.0 (LGPL-2.1), libwebp 1.6.0
  (BSD-3-Clause), libxml2 2.15.3 (MIT), libuavs3d 1.2.1 (BSD-3-Clause), libass 0.17.5 (ISC),
  FreeType 2.14.3 (FTL), HarfBuzz 14.3.1 (MIT), and FriBidi 1.0.16 (LGPL-2.1-or-later).
  The list and the versions come from the FFmpeg configure string embedded in the shipped
  framework, the framework's symbol table, and the version pins in
  `debugly/MRFFToolChainBuildShell` at the commit recorded by the `debugly/fsplayer` 1.1.5 tag.
  FFmpeg was built with `--disable-gpl --disable-nonfree`, so it stays LGPL. The
  `libspeex`, `libvorbis`, and `opencore-amr` decoders named in that configure string are
  FFmpeg's built-in implementations; no such library is linked, so none is listed. The
  texts are license files only; source offers and relinking rights still need a separate
  compliance review before distribution, see [FSPlayerIntegration.md](FSPlayerIntegration.md).

## Validation

Only syntax/file-format checks are performed by default. Building, running,
and test execution require explicit user approval.
