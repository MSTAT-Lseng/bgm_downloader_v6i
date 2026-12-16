// BgmFavorite
// Local, file-backed store for the user's favorites. No network access.

import Foundation

/// Stores favorites as a JSON array in a single file under Application Support.
///
/// The actor serializes all access, so multiple callers can safely share a store.
/// Each operation reloads the file, keeping instances consistent with each other.
///
/// Usage:
/// ```swift
/// let store = FavoriteStore()
/// try await store.addOrUpdateFavorite(subjectID: 12, status: .doing)
/// let favorites = try await store.listFavorites()
/// ```
public actor FavoriteStore {
    /// Default location of the favorites file.
    public static let defaultFileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("BgmDownloader/favorites.json", isDirectory: false)
    }()

    private let fileURL: URL
    private let now: @Sendable () -> Date

    /// - Parameters:
    ///   - fileURL: Location of the JSON backing file. Defaults to `defaultFileURL`.
    ///   - now: Clock used for timestamps. Injectable for deterministic tests.
    public init(
        fileURL: URL = FavoriteStore.defaultFileURL,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.fileURL = fileURL
        self.now = now
    }

    /// All favorites, most recently updated first.
    public func listFavorites() throws -> [FavoriteEntry] {
        try loadEntries().sorted { $0.updatedAt > $1.updatedAt }
    }

    /// The favorite for a subject, or `nil` when that subject is not favorited.
    public func favorite(forSubjectID subjectID: Int) throws -> FavoriteEntry? {
        guard subjectID >= 1 else {
            throw FavoriteStoreError.invalidSubjectID(subjectID)
        }
        return try loadEntries().first { $0.subjectID == subjectID }
    }

    /// Adds a favorite, or replaces all mutable fields of an existing one while
    /// preserving its original `createdAt`.
    ///
    /// - Returns: The entry as stored, including its timestamps.
    @discardableResult
    public func addOrUpdateFavorite(
        subjectID: Int,
        status: FavoriteStatus,
        rating: Int? = nil,
        comment: String? = nil
    ) throws -> FavoriteEntry {
        guard subjectID >= 1 else {
            throw FavoriteStoreError.invalidSubjectID(subjectID)
        }
        if let rating, !(1...10).contains(rating) {
            throw FavoriteStoreError.invalidRating(rating)
        }

        var entries = try loadEntries()
        let timestamp = now()
        let entry: FavoriteEntry

        if let index = entries.firstIndex(where: { $0.subjectID == subjectID }) {
            entry = FavoriteEntry(
                subjectID: subjectID,
                status: status,
                rating: rating,
                comment: comment,
                createdAt: entries[index].createdAt,
                updatedAt: timestamp
            )
            entries[index] = entry
        } else {
            entry = FavoriteEntry(
                subjectID: subjectID,
                status: status,
                rating: rating,
                comment: comment,
                createdAt: timestamp,
                updatedAt: timestamp
            )
            entries.append(entry)
        }

        try save(entries)
        BgmFavorite.logger.i("Saved favorite subject \(subjectID) (status=\(status.rawValue), rating=\(rating.map(String.init) ?? "none"))")
        return entry
    }

    /// Removes the favorite for a subject.
    ///
    /// - Returns: `true` when an entry was removed, `false` when none existed.
    @discardableResult
    public func removeFavorite(subjectID: Int) throws -> Bool {
        guard subjectID >= 1 else {
            throw FavoriteStoreError.invalidSubjectID(subjectID)
        }

        var entries = try loadEntries()
        guard let index = entries.firstIndex(where: { $0.subjectID == subjectID }) else {
            return false
        }
        entries.remove(at: index)
        try save(entries)
        BgmFavorite.logger.i("Removed favorite subject \(subjectID)")
        return true
    }

    // MARK: - Persistence

    private func loadEntries() throws -> [FavoriteEntry] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }

        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            BgmFavorite.logger.e("Failed to read favorites file at \(fileURL.path)", error: error)
            throw FavoriteStoreError.loadFailed(fileURL, String(describing: error))
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode([FavoriteEntry].self, from: data)
        } catch {
            BgmFavorite.logger.e("Favorites file is corrupted at \(fileURL.path)", error: error)
            throw FavoriteStoreError.corruptedFile(fileURL)
        }
    }

    private func save(_ entries: [FavoriteEntry]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        let data: Data
        do {
            data = try encoder.encode(entries)
        } catch {
            BgmFavorite.logger.e("Failed to encode \(entries.count) favorite entries", error: error)
            throw FavoriteStoreError.saveFailed(fileURL, String(describing: error))
        }

        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: fileURL, options: .atomic)
            BgmFavorite.logger.v("Persisted \(entries.count) favorite entries to disk")
        } catch {
            BgmFavorite.logger.e("Failed to write favorites file at \(fileURL.path)", error: error)
            throw FavoriteStoreError.saveFailed(fileURL, String(describing: error))
        }
    }
}
