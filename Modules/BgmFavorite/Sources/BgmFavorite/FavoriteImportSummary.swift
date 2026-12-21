// BgmFavorite
// Result summary returned when merging a batch of imported favorite entries.

import Foundation

/// Counts describing how a batch of imported entries was merged into the local store.
public struct FavoriteImportSummary: Equatable, Sendable {
    /// Entries added because the subject was not favorited locally.
    public let inserted: Int
    /// Local entries replaced because the imported entry was updated more recently.
    public let overwritten: Int
    /// Imported entries ignored because the local entry is at least as recent.
    public let keptLocal: Int

    public init(inserted: Int, overwritten: Int, keptLocal: Int) {
        self.inserted = inserted
        self.overwritten = overwritten
        self.keptLocal = keptLocal
    }

    /// Whether the batch contained no entries at all.
    public var isEmpty: Bool {
        inserted == 0 && overwritten == 0 && keptLocal == 0
    }
}
