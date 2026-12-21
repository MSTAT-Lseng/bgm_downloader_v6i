# BgmImportExport

## Status

Implemented and wired into the Settings tab as the `导入导出` group.

## Responsibility

Exports the user's favorites and installed search source modules into a single `.zip`
archive, and imports such an archive (or any of its unpacked parts) back into the
local stores.

## Archive layout

```
import-export.json          manifest (format version, favorites path, source descriptors)
favorites/favorites.json    JSON array of FavoriteEntry, same schema as the local store
sources/<package>.zip       byte-identical copies of the installed source packages
```

The archive can be unpacked with any standard tool; `favorites/favorites.json` and every
`sources/*.zip` are accepted as standalone import payloads.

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
- `ZIPFoundation` `0.9.19` (exact)

## Public API

- `ImportExportService` (actor):
  - `init(favoriteStore:sourceModuleStore:now:)`
  - `exportArchive(to:) async throws -> URL`
  - `importPayload(from:) async throws -> ImportExportResult`
- `ImportExportCoordinator` — `@MainActor`; `exportArchive(from:)` and `importArchive(from:)`,
  plus `onImportFinished` so the App target can refresh the favorites and source tabs.
- `ImportExportResult` — `payloadKind`, `favorites`, `sources`, `hasFailures`,
  `didChangeContent`, `summaryMessage`.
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
