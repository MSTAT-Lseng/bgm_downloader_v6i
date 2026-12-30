# BgmImportExport

## Status

Implemented and wired into the Settings tab as the `导入导出` group.

## Responsibility

Exports the user's favorites, installed search source modules, URL rewrite rules,
and playback preferences into a single `.zip` archive, and imports such an archive
(or any of its unpacked parts) back into the local stores.

## Archive layout

```
import-export.json          manifest (format version, favorites path, source descriptors, URL rewrite path, playback preferences path)
favorites/favorites.json    JSON array of FavoriteEntry, same schema as the local store
sources/<package>.zip       byte-identical copies of the installed source packages
url-rewrite/rules.json      JSON array of URLRewriteRule, same schema as the local store
playback/preferences.json   long-press speed, double-tap seek duration, and max concurrent downloads (PlaybackPreferences)
```

The archive can be unpacked with any standard tool; `favorites/favorites.json`, every
`sources/*.zip`, `url-rewrite/rules.json`, and `playback/preferences.json` are accepted
as standalone import payloads.

## Import rules

- **Favorites**: a subject that is not favorited locally is inserted. An existing local
  entry is replaced only when the imported entry has a strictly newer `updatedAt`;
  otherwise the local entry is kept. All fields are exported (`status`, `rating`,
  `comment`, `createdAt`, `updatedAt`). The batch is validated before anything is written,
  so an invalid entry aborts the import and leaves the collection untouched.
- **Search sources**: an unknown package is validated and installed. An installed package
  with the same `versionCode` or a newer one is skipped as up to date. A newer candidate
  goes through `SourceModuleStore.installOrUpdate`, which verifies publisher pinning
  (`SourceSignatureVerifier.verifyUpdate`); a failure is reported per source and never
  aborts the rest of the import.
- The exported enable state and relative priority order are restored for the sources that
  were actually imported. Per-source persistent data and cookies are not exported.
- **URL rewrite rules**: unknown names are inserted at the top in archive order as user
  rules. Existing built-in rules are skipped. Existing user rules are updated in place
  only when `imported.version > local.version`. Invalid entries are skipped and counted.
- **Playback & download preferences**: `long_press_playback_rate`, `double_tap_seek_seconds`,
  and optional `max_concurrent_downloads` are validated against `LongPressPlaybackRate`,
  `DoubleTapSeekDuration`, and `ConcurrentDownloadLimit`. Valid payloads update local
  `PlaybackPreferences` (posting `didChangeNotification` when a value changes).
  Unsupported values are reported as a failure without modifying local settings.
  Older archives without `playback_preferences_file` report `.notPresent` and leave local
  settings unchanged; older `preferences.json` payloads without `max_concurrent_downloads`
  leave the local concurrent download limit unchanged.

## Structure

- `Modules/BgmImportExport/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmImportExport/Sources/BgmImportExport/BgmImportExport.swift` — module version constant and logger.
- `ImportExportModels.swift` — archive layout constants, manifest models, `ImportExportResult` and its Chinese summary.
- `ImportExportError.swift` — localized error enum.
- `ImportExportZip.swift` — ZIP reading/writing built on ZIPFoundation with entry-count, per-entry, and total size limits plus path-traversal rejection.
- `ImportExportService.swift` — `actor` driving export and import against `FavoriteStore` and `SourceModuleStore`.
- `ImportExportCoordinator.swift` — UIKit coordinator: export via `UIActivityViewController`, import via `UIDocumentPickerViewController`, blocking progress overlay (black dim layer — 50% in dark mode, 25% in light mode — with a centered elevated card: dark surface with white text in dark mode, white surface with black text in light mode), result alert.
- `Modules/BgmImportExport/Tests/BgmImportExportTests/` — favorites merge rules, full round trip, source upgrade, standalone payloads, and failure reporting.

## Dependencies

- `BgmCore`, `BgmLogger`
- `BgmFavorite`
- `BgmSourceModule`
- `BgmURLRewrite`
- `ZIPFoundation` `0.9.19` (exact)

## Public API

- `ImportExportService` (actor):
  - `init(favoriteStore:sourceModuleStore:urlRewriteStore:playbackPreferences:now:)`
  - `exportArchive(to:) async throws -> URL`
  - `importPayload(from:) async throws -> ImportExportResult`
- `ImportExportCoordinator` — `@MainActor`; `exportArchive(from:)` and `importArchive(from:)`,
  plus `onImportFinished` so the App target can refresh the favorites and source tabs.
- `ImportExportResult` — `payloadKind`, `favorites`, `sources`, `urlRewrite`,
  `playbackPreferences`, `hasFailures`, `didChangeContent`, `summaryMessage`.
- `ImportExportError` — `fileReadFailed`, `unsupportedPayload`, `unreadableArchive`,
  `malformedManifest`, `unsupportedFormatVersion`, `exportFailed`.

## Integration

- `BgmSettings` exposes `SettingsViewController.ImportExportActions` (`onExport` / `onImport`)
  so the settings module keeps its existing dependency set; the group is hidden when the
  App target supplies no actions.
- `MainTabBarController` builds the coordinator over the shared `FavoriteStore` and
  `SourceModuleStore` and reloads both tabs after an import.

## Validation Policy

Only syntax/file-format checks are performed by default. Building and running tests
require explicit user approval.
