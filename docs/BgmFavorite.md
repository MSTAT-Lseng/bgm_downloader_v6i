# BgmFavorite

## Status

Local persistence layer implemented (no UI). The favorites tab in the App target
still shows a placeholder.

## Responsibility

Bangumi favorites feature. Stores the user's own collection records locally on
the device. It does not call the Bangumi API and does not store display metadata
such as titles or covers; consumers resolve those from `subjectID`.

## Structure

- `Modules/BgmFavorite/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmFavorite/Sources/BgmFavorite/BgmFavorite.swift` — module entry point.
- `Modules/BgmFavorite/Sources/BgmFavorite/FavoriteModels.swift` — `FavoriteStatus` and `FavoriteEntry`.
- `Modules/BgmFavorite/Sources/BgmFavorite/FavoriteStoreError.swift` — store error enum with Chinese display messages.
- `Modules/BgmFavorite/Sources/BgmFavorite/FavoriteStore.swift` — file-backed `actor` store.
- `Modules/BgmFavorite/Tests/BgmFavoriteTests/` — store CRUD, validation and model tests.

## Dependencies

- `BgmCore`
- Foundation

## Public API

- `FavoriteStatus: String, Codable, Equatable, Sendable, CaseIterable` — collection states `wish`, `doing`, `collect`, `onHold` (`"on_hold"`), `dropped`, with `displayName` in Chinese.
- `FavoriteEntry: Codable, Equatable, Sendable, Identifiable` — `subjectID`, `status`, optional `rating` (1–10) and `comment`, `createdAt`, `updatedAt`; `id` equals `subjectID`.
- `FavoriteStoreError: Error, Equatable, LocalizedError` — `invalidSubjectID`, `invalidRating`, `loadFailed`, `corruptedFile`, `saveFailed`.
- `FavoriteStore` (actor):
  - `static let defaultFileURL` — `Application Support/BgmDownloader/favorites.json`.
  - `init(fileURL:now:)` — injectable backing file and clock (for tests).
  - `listFavorites() throws -> [FavoriteEntry]` — all entries, most recently updated first.
  - `favorite(forSubjectID:) throws -> FavoriteEntry?` — query one subject.
  - `addOrUpdateFavorite(subjectID:status:rating:comment:) throws -> FavoriteEntry` — insert or replace mutable fields while preserving `createdAt`.
  - `removeFavorite(subjectID:) throws -> Bool` — delete; returns whether an entry existed.

## Persistence details

- Entries are stored as a JSON array with ISO-8601 dates and sorted keys.
- Writes are atomic; parent directories are created as needed.
- Each operation reloads the file, so multiple `FavoriteStore` instances stay consistent.
- A malformed backing file throws `FavoriteStoreError.corruptedFile` rather than silently resetting the collection.
