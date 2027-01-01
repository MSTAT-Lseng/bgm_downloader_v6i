# BgmSourceModule

## Status

Local package persistence layer, remote YAML update client, and UIKit management screens implemented; wired into `MainTabBarController` as the `源` tab.

## Responsibility

Manages installed `.zip` search source modules on device:
- Importing `.zip` packages from local files (`UIDocumentPickerViewController`) or remote `http(s)://` URLs.
- Enabling/disabling sources and adjusting their priority sort order.
- Inspecting all 12 basic properties, capability flags, parser compatibility, and publisher signature status.
- Opening the module's official website and developer website.
- Launching `SourceCookieVerificationViewController` for captcha/cookie verification and clearing per-source persistent storage/cookies.
- Checking `updateUrl` YAML update manifests, verifying optional `sha256` checksums and publisher signatures (`SourceSignatureVerifier.verifyUpdate`), and upgrading installed modules while preserving `isEnabled`, sort order, and persistent storage.
- Uninstalling modules (removing the `.zip` archive, cached icon, and associated `SourcePersistentStore` data).
- Supporting source selection and search for the subject detail watch action in a medium/large bottom sheet. Source rows show an icon and name; tapping a source expands indented search results directly below it. The editable keyword stays pinned to the bottom above the safe area or keyboard. Tapping a source again collapses its results; changing the keyword clears previous results, and submitting searches the last selected source.
- Opening a selected search result on an independent screen in the subject detail navigation stack (`SourcePlaybackViewController.makeDestinationViewController(session:item:)`). With native episode parsing, the FSPlayer surface stays fixed while the inline line menu (trailing opposite the `选择集数` header) scrolls with the episode list. The menu initially selects the first nonempty group in source order. Switching groups changes only the list and leaves any playback or pending resolution in progress. Tapping an episode resolves its stream or opens the in-app WebView when native video parsing is disabled or omitted. Without native episode parsing, selecting a search result opens the in-app WebView (`SourceBrowserViewController`) directly. Cookie verification retries the interrupted stage once automatically. Repeated challenges require an explicit retry.

## Structure

- `Modules/BgmSourceModule/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmSourceModule/Sources/BgmSourceModule/`
  - `BgmSourceModule.swift` — Module version constant (`1.0.0`).
  - `SourceModuleError.swift` — Localized errors with Chinese display descriptions.
  - `SourceModuleModels.swift` — `SourceCapabilitySummary`, `SourceSignatureMode`, `InstalledSourceRecord`, `SourceInstallOutcome`, `SourceStorageUsageSummary`, `SourceRemoteUpdateManifest`, `SourceUpdateCheckResult`.
  - `SourceModuleStore.swift` — File-backed `actor` managing `index.json`, `Packages/`, `Icons/`, and `SourceParserSession` instantiation.
  - `SourceUpdateClient.swift` — Remote `.zip` downloader and `updateUrl` YAML update checker/installer.
  - `SourceIconLoader.swift` — Local/remote icon loader with ImageIO downsampling and memory caching.
  - `SourceModuleCell.swift` — Single-column source row with icon, metadata, capability badges, and enable switch.
  - `SourceManagementViewController.swift` — Entry view controller for the `源` tab (import menu, drag-to-reorder mode, swipe actions, empty state).
  - `SourceDetailViewController.swift` — Inset-grouped detail controller for inspecting metadata, triggering Cookie verification, checking updates, clearing persistent storage, or uninstalling.
  - `SourceWatchViewController.swift` — Bottom-sheet source selection with cached icons, per-source sessions and inline results, a keyboard-aware bottom search field, result selection callback, and verification/retry flow.
  - `PlaybackAmbientProcessor.swift` — Off-main-thread Core Image sampler and `PlaybackAmbientLightView` producing blurred, edge-mirrored strips from live video frames for the dark frosted title bar and backlit curtain glow on the bottom section.
  - `PlaybackNavigationBarView.swift` — Standalone fixed-dark navigation bar owned by playback screens (with light status bar, solid black idle backdrop, and real-time dark frosted glass layer with a ~0.80 dark scrim driven by the upper video frame) so the parent navigation controller's shared bar is never mutated or leaked.
  - `SourcePlaybackViewController.swift` — Native player, fixed dark-gray bottom section (distinct from the pure black player) with an inline transparent line-selection menu trailing the `选择集数` header (blue with multiple lines, white with a single line, single downward chevron) and translucent episode cards letting the backlit ambient glow shine through, plus optional top-right download action (`SourcePlaybackDownloadContext`). Owns an isolated `PlaybackNavigationBarView` while hiding the parent's shared navigation bar so presented sheets and alerts remain system-adaptive. Playback, retry, and manual WebView fallback use the original group and episode indices independently of the currently displayed group.
  - `SourceOfflinePlayerViewController.swift` — Offline local file player backed by `SourceNativePlayerView` with the same isolated dark frosted title bar, fixed dark-gray bottom surface, ambient stage lighting, and translucent metadata cards.
  - `Resources/` — Bundled player status images (`player_select_episode.png`, `player_load_failed.png`) loaded via `Bundle.module`.
  - `SourceNativePlayerView.swift` — Internal native player view backed by the Objective-C `SourcePlayerBridge` adapter and official FSPlayer binary package. `SourceNativePlayerOrientation.supportedInterfaceOrientations(for:)` exposes the orientation hook used by the App delegate for the fullscreen controller.
  - `SourceWebViewDataStore.swift` — Global persistent `WKWebsiteDataStore` manager shared across source browser WebViews (Cookies, `localStorage`, `IndexedDB`, and disk-backed `sessionStorage`), isolated from `SourcePersistentStore` and other in-app requests, and unaffected by module uninstallation. Exposes `clearAllData()`.
  - `SourceBrowserViewController.swift` — In-app `WKWebView` fallback for non-native search, episode, and video stages backed by `SourceWebViewDataStore.shared`, preserving HTTP request method, headers, and body while injecting module-declared `WKUserScript`s (`webView.scripts`) and persistent `sessionStorage` bridging without syncing cookies with `SourcePersistentStore`.
- `Modules/BgmSourceModule/Tests/BgmSourceModuleTests/` — Install, reorder, toggle, storage cleanup, uninstall, and signed remote YAML update tests.

## Dependencies

- `BgmCore`
- `BgmSourceParser`
- FSPlayer `1.1.5`, pinned through the official `https://github.com/debugly/fsplayer-spm.git` package. The FFmpeg playback engine receives the resolved headers, effective User-Agent, and per-source cookies. The source adapter supplies native playback controls and presents fullscreen playback using UIKit APIs. See `FSPlayerIntegration.md` for integration and distribution details.
- Apple system frameworks: `Foundation`, `UIKit`, `WebKit`, `AVFoundation`, `MediaPlayer`, `CoreImage`, `ImageIO`, `UniformTypeIdentifiers`, `CryptoKit`

## Public API

- `SourceModuleStore` (actor):
  - `static let defaultDirectoryURL` — `Application Support/BgmDownloader/SourceModules/`.
  - `listSources(onlyEnabled:) throws -> [InstalledSourceRecord]`
  - `source(forPackageName:) throws -> InstalledSourceRecord?`
  - `localIconData(forPackageName:) throws -> Data?`
  - `installedArchiveData(forPackageName:) throws -> Data` — raw `.zip` bytes of the installed archive, used by import/export backups.
  - `loadPackage(forPackageName:validateCompatibility:verifyCryptographicSignature:) throws -> SourcePackage`
  - `makeSession(forPackageName:httpTransport:runtimeConfiguration:) throws -> SourceParserSession`
  - `makeEnabledSessions(httpTransport:runtimeConfiguration:) throws -> [(record: InstalledSourceRecord, session: SourceParserSession)]`
  - `installOrUpdate(zipData:) throws -> SourceInstallOutcome`
  - `installOrUpdate(fromLocalFileURL:) throws -> SourceInstallOutcome`
  - `setEnabled(_:forPackageName:) throws -> InstalledSourceRecord`
  - `moveSource(from:to:) throws -> [InstalledSourceRecord]`
  - `storageUsage(forPackageName:) throws -> SourceStorageUsageSummary` — includes key count, cookie count, and whether headless WebView authorization is recorded.
  - `clearPersistentData(forPackageName:) throws` — clears saved key-value entries, cookies, and resets persisted headless WebView authorization.
  - `uninstall(packageName:) throws -> Bool` — removes the `.zip` archive, cached icon, persistent storage, cookies, and headless WebView authorization.
- `SourceUpdateClient`:
  - `downloadZip(fromURLString:) async throws -> Data` / `downloadZip(from:) async throws -> Data`
  - `downloadAndInstall(from:expectedPackageName:in:) async throws -> SourceInstallOutcome` — downloads a remote `.zip`, verifies its cryptographic signature (when signed) and optional `expectedPackageName`, and installs/updates it via `SourceModuleStore` (enforcing publisher signature pinning on upgrades).
  - `checkForUpdate(for:currentParserVersion:) async throws -> SourceUpdateCheckResult`
  - `performUpdate(for:using:in:) async throws -> SourceInstallOutcome`
  - `SourceLaunchUpdate` retains a checked installed record and remote manifest.
  - `checkForLaunchUpdates(among:)` samples up to five installed sources that declare `updateUrl`;
    failures are logged and omitted. `performLaunchUpdates(_:in:)` silently applies confirmed updates
    and returns successful records.
- `SourceManagementViewController(store:updateClient:onInstallRecommendedSources:)` — Root UI for the `源` tab; exposes `reloadSources()` and `importSource(fromLocalFileURL:)`. When `onInstallRecommendedSources` is provided, the add menu and empty-state action sheet include "安装推荐模块".
- `SourceDetailViewController(record:store:updateClient:onDidUpdateRecord:onDidUninstall:)` — Detail and maintenance UI for one installed source.
- `SourceWatchViewController(keyword:store:)` — Watch flow entry, presented by the App target inside a navigation controller using `.pageSheet` with medium/large detents, a grabber, and a close button (on iOS 26+, uses transparent views with native Liquid Glass at `.medium()` transitioning to a solid `.systemGroupedBackground` at `.large()` via `UIColorEffect` on iOS 26.1+). The App target injects the shared source store and subject display title through `onWatchTapped`; no dependency on `BgmSubjectDetail` is introduced. `onSelectResult` supplies the existing `SourceParserSession` and selected `SourceSearchItem`, and `onOpenWebView` supplies the in-app WebView controller when a source falls back to WebView during search; the App dismisses the source sheet and pushes the destination on the detail screen's navigation stack. Without host callbacks, the controller presents playback or the in-app WebView in a full-screen navigation controller instead of inside the draggable sheet.
- `SourcePlaybackViewController(session:item:onRequestDownload:)` — Native playback and episode selection for a search result; `SourcePlaybackViewController.makeDestinationViewController(session:item:onRequestDownload:)` routes directly to the in-app WebView when native episode parsing is not configured, or returns `SourcePlaybackViewController` otherwise. Owns an isolated fixed-dark frosted `PlaybackNavigationBarView` (sampled in real time from the upper video frame with a ~0.80 dark scrim) while hiding the parent navigation controller's shared bar, and renders a fixed dark-gray bottom section (`#161618`) with real-time backlit curtain lighting, a transparent inline line-selector trailing the `选择集数` header, and translucent episode cards (keeping presented sheets and alerts system-adaptive). Supports push navigation and full-screen modal navigation with a close button when it is the root screen, plus `pausePlayback()`.
- `SourceOfflinePlayerViewController(fileURL:seriesTitle:episodeTitle:sourceInfo:fileSizeBytes:)` — Local offline playback UI backed by FSPlayer, using the same isolated dark frosted `PlaybackNavigationBarView`, fixed dark-gray bottom section, backlit ambient glow, and translucent metadata cards (keeping presented alerts system-adaptive).
- `SourceWebViewDataStore` (`@MainActor`):
  - `static let shared` — global persistent store used by `SourceBrowserViewController` (isolated from `SourcePersistentStore` and `HTTPCookieStorage.shared`; uses `WKWebsiteDataStore(forIdentifier:)` on iOS 17+ and `.default()` on iOS 15–16, plus `Application Support/BgmDownloader/WebViewStorage/session_storage.json`).
  - `websiteDataStore` — underlying `WKWebsiteDataStore`.
  - `clearAllData() async throws` — clears all global WebView cookies, `localStorage`, `IndexedDB`, `sessionStorage`, and website caches.

## Validation Policy

Only syntax and type-level checks (`swiftc -parse`, `swiftc -typecheck`) are run by default. Building and running tests require explicit user approval.
