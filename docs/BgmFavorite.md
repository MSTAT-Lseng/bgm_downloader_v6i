# BgmFavorite

## Status

Local persistence layer and UI implemented; wired as the favorites tab and detail favorite editor in `MainTabBarController`.

## Responsibility

Bangumi favorites feature. Stores the user's own collection records locally on
the device and renders both the favorites tab list and the favorite editor sheet.
The persistence layer does not call the Bangumi API and does not store display
metadata such as titles or covers; `FavoritesViewController` resolves those
lazily via an injected `MetadataLoader` closure from the App target.

## Structure

- `Modules/BgmFavorite/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmFavorite/Sources/BgmFavorite/BgmFavorite.swift` — module version constant.
- `Modules/BgmFavorite/Sources/BgmFavorite/FavoriteModels.swift` — `FavoriteStatus`, `FavoriteFilter`, `FavoriteSubjectMetadata`, and `FavoriteEntry`.
- `Modules/BgmFavorite/Sources/BgmFavorite/FavoriteStoreError.swift` — store error enum with Chinese display messages.
- `Modules/BgmFavorite/Sources/BgmFavorite/FavoriteStore.swift` — file-backed `actor` store.
- `Modules/BgmFavorite/Sources/BgmFavorite/FavoritesViewController.swift` — entry UIViewController for the favorites tab (top status filter bar, single-column list, pull-to-refresh, lazy metadata caching, empty/error states).
- `Modules/BgmFavorite/Sources/BgmFavorite/FavoriteStatusFilterBarView.swift` — scrollable pill filter bar (`全部`, `想看`, `在看`, `看过`, `搁置`, `抛弃`) with item counts.
- `Modules/BgmFavorite/Sources/BgmFavorite/FavoriteSubjectCell.swift` — single-column cell with cover thumbnail, title, status badge, personal rating, comment preview, and update date.
- `Modules/BgmFavorite/Sources/BgmFavorite/FavoriteEditorViewController.swift` — modal sheet editor for setting collection status, personal rating (1–10), optional comment, or removing a favorite.
- `Modules/BgmFavorite/Sources/BgmFavorite/FavoriteCoverImageLoader.swift` — cover image loader with ImageIO downsampling, off-main-thread decoding, caching, and deduplication.
- `Modules/BgmFavorite/Tests/BgmFavoriteTests/` — store CRUD, validation, filter, and model tests.

## Dependencies

- `BgmCore`
- Foundation
- UIKit / ImageIO (for UI screens and cover image loading)

## Public API

- `FavoriteStatus: String, Codable, Equatable, Sendable, CaseIterable` — collection states `wish`, `doing`, `collect`, `onHold` (`"on_hold"`), `dropped`, with Chinese `displayName`, `symbolName`, and UIKit `accentColor`.
- `FavoriteFilter: Equatable, Hashable, Sendable` — `.all` or `.status(FavoriteStatus)`, with `allFilters`, Chinese `displayName`, and `filter(_:)`.
- `FavoriteSubjectMetadata: Equatable, Sendable` — externally resolved display metadata (`title`, `coverURL`, `airDate`, `ratingScore`, `ratingTotal`).
- `FavoriteEntry: Codable, Equatable, Sendable, Identifiable` — `subjectID`, `status`, optional `rating` (1–10) and `comment`, `createdAt`, `updatedAt`; `id` equals `subjectID`.
- `FavoriteStoreError: Error, Equatable, LocalizedError` — `invalidSubjectID`, `invalidRating`, `loadFailed`, `corruptedFile`, `saveFailed`.
- `FavoriteStore` (actor):
  - `static let defaultFileURL` — `Application Support/BgmDownloader/favorites.json`.
  - `init(fileURL:now:)` — injectable backing file and clock (for tests).
  - `listFavorites() throws -> [FavoriteEntry]` — all entries, most recently updated first.
  - `favorite(forSubjectID:) throws -> FavoriteEntry?` — query one subject.
  - `addOrUpdateFavorite(subjectID:status:rating:comment:) throws -> FavoriteEntry` — insert or replace mutable fields while preserving `createdAt`.
  - `importFavorites(_:) throws -> FavoriteImportSummary` — merge a batch of imported entries in one atomic write; inserts unknown subjects, replaces a local entry only when the imported `updatedAt` is strictly newer, otherwise keeps the local entry.
  - `removeFavorite(subjectID:) throws -> Bool` — delete; returns whether an entry existed.
- `FavoriteImportSummary: Equatable, Sendable` — `inserted`, `overwritten`, `keptLocal` counts returned by `importFavorites(_:)`.
- `FavoritesViewController` — entry view controller for the favorites tab; accepts `store`, optional `metadataLoader`, `onSelectFavorite`, and optional `onOpenDownloads` (shows a top-right download bar button when provided), and exposes `reloadFavorites()` and `updateCachedMetadata(_:forSubjectID:)`.
- `FavoriteEditorViewController` — modal editor sheet; accepts `subjectID`, optional `subjectTitle`, `existingEntry`, `store`, `onDidSave`, and `onDidRemove`. On iOS 26+, uses transparent sheet backgrounds and `.tertiarySystemFill` comment container styling so the App target's `.medium()` Liquid Glass transitions cleanly to a solid `.systemBackground` at `.large()` (via `UIColorEffect` on iOS 26.1+).

## Persistence details

- Entries are stored as a JSON array with ISO-8601 dates and sorted keys.
- Writes are atomic; parent directories are created as needed.
- Each operation reloads the file, so multiple `FavoriteStore` instances stay consistent.
- A malformed backing file throws `FavoriteStoreError.corruptedFile` rather than silently resetting the collection.
