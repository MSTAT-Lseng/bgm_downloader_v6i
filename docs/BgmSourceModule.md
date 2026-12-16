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
- Supporting the subject detail watch action in a medium/large bottom sheet. Source rows show an icon and name; tapping a source expands indented search results directly below it. The editable keyword stays pinned to the bottom above the safe area or keyboard. Tapping a source again collapses its results; changing the keyword clears previous results, and submitting searches the last selected source. Result selection continues to grouped episodes and video or browser fallback. Cookie verification retries the interrupted stage once automatically; repeated challenges require an explicit retry.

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
  - `SourceWatchViewController.swift` — Bottom-sheet source selection with cached icons, per-source sessions and inline results, a keyboard-aware bottom search field, episode selection, and verification/retry flow.
  - `SourceBrowserViewController.swift` — Isolated WebKit browser/media view preserving HTTP request method, headers, body, and per-source cookies. Resolved streams use WebKit playback; supported formats depend on iOS WebKit, and arbitrary request headers are only supplied on the initial navigation.
- `Modules/BgmSourceModule/Tests/BgmSourceModuleTests/` — Install, reorder, toggle, storage cleanup, uninstall, and signed remote YAML update tests.

## Dependencies

- `BgmCore`
- `BgmSourceParser`
- Apple system frameworks: `Foundation`, `UIKit`, `WebKit`, `ImageIO`, `UniformTypeIdentifiers`, `CryptoKit`

## Public API

- `SourceModuleStore` (actor):
  - `static let defaultDirectoryURL` — `Application Support/BgmDownloader/SourceModules/`.
  - `listSources(onlyEnabled:) throws -> [InstalledSourceRecord]`
  - `source(forPackageName:) throws -> InstalledSourceRecord?`
  - `localIconData(forPackageName:) throws -> Data?`
  - `loadPackage(forPackageName:validateCompatibility:verifyCryptographicSignature:) throws -> SourcePackage`
  - `makeSession(forPackageName:httpTransport:runtimeConfiguration:) throws -> SourceParserSession`
  - `makeEnabledSessions(httpTransport:runtimeConfiguration:) throws -> [(record: InstalledSourceRecord, session: SourceParserSession)]`
  - `installOrUpdate(zipData:) throws -> SourceInstallOutcome`
  - `installOrUpdate(fromLocalFileURL:) throws -> SourceInstallOutcome`
  - `setEnabled(_:forPackageName:) throws -> InstalledSourceRecord`
  - `moveSource(from:to:) throws -> [InstalledSourceRecord]`
  - `storageUsage(forPackageName:) throws -> SourceStorageUsageSummary`
  - `clearPersistentData(forPackageName:) throws`
  - `uninstall(packageName:) throws -> Bool`
- `SourceUpdateClient`:
  - `downloadZip(fromURLString:) async throws -> Data` / `downloadZip(from:) async throws -> Data`
  - `checkForUpdate(for:currentParserVersion:) async throws -> SourceUpdateCheckResult`
  - `performUpdate(for:using:in:) async throws -> SourceInstallOutcome`
- `SourceManagementViewController(store:updateClient:)` — Root UI for the `源` tab; exposes `reloadSources()` and `importSource(fromLocalFileURL:)`.
- `SourceDetailViewController(record:store:updateClient:onDidUpdateRecord:onDidUninstall:)` — Detail and maintenance UI for one installed source.
- `SourceWatchViewController(keyword:store:)` — Watch flow entry, presented by the App target inside a navigation controller using `.pageSheet` with medium/large detents, a grabber, and a close button. The App target injects the shared source store and subject display title through `onWatchTapped`; no dependency on `BgmSubjectDetail` is introduced.

## Validation Policy

Only syntax and type-level checks (`swiftc -parse`, `swiftc -typecheck`) are run by default. Building and running tests require explicit user approval.
