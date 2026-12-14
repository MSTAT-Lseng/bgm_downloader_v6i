import Foundation
import XCTest
@testable import BgmFavorite

final class BgmFavoriteTests: XCTestCase {

    private var directoryURL: URL!
    private var fileURL: URL!
    private var currentTime: Date!
    private var store: FavoriteStore!

    override func setUp() async throws {
        try await super.setUp()
        directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("BgmFavoriteTests-\(UUID().uuidString)", isDirectory: true)
        fileURL = directoryURL.appendingPathComponent("favorites.json", isDirectory: false)
        currentTime = Date(timeIntervalSince1970: 1_000)
        store = FavoriteStore(fileURL: fileURL, now: { self.currentTime })
    }

    override func tearDown() async throws {
        if FileManager.default.fileExists(atPath: directoryURL.path) {
            try? FileManager.default.removeItem(at: directoryURL)
        }
        store = nil
        try await super.tearDown()
    }

    // MARK: - Add / update

    func testAddFavoritePersistsEntry() async throws {
        let entry = try await store.addOrUpdateFavorite(subjectID: 12, status: .wish)

        XCTAssertEqual(entry.subjectID, 12)
        XCTAssertEqual(entry.status, .wish)
        XCTAssertEqual(entry.createdAt, currentTime)
        XCTAssertEqual(entry.updatedAt, currentTime)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func testUpdateFavoritePreservesCreatedAtAndReplacesFields() async throws {
        try await store.addOrUpdateFavorite(
            subjectID: 12,
            status: .wish,
            rating: 8,
            comment: "期待"
        )
        currentTime = Date(timeIntervalSince1970: 2_000)
        let updated = try await store.addOrUpdateFavorite(
            subjectID: 12,
            status: .collect,
            rating: 9,
            comment: "好看"
        )

        XCTAssertEqual(updated.status, .collect)
        XCTAssertEqual(updated.rating, 9)
        XCTAssertEqual(updated.comment, "好看")
        XCTAssertEqual(updated.createdAt, Date(timeIntervalSince1970: 1_000))
        XCTAssertEqual(updated.updatedAt, currentTime)

        let favorites = try await store.listFavorites()
        XCTAssertEqual(favorites.count, 1, "Updating must not create a duplicate")
    }

    func testAddFavoriteWithNilRatingClearsPreviousRating() async throws {
        try await store.addOrUpdateFavorite(subjectID: 12, status: .doing, rating: 7)
        let updated = try await store.addOrUpdateFavorite(subjectID: 12, status: .doing)

        XCTAssertNil(updated.rating)
        XCTAssertNil(updated.comment)
    }

    // MARK: - Query

    func testFavoriteForSubjectReturnsEntryOrNil() async throws {
        try await store.addOrUpdateFavorite(subjectID: 12, status: .doing)

        XCTAssertEqual(try await store.favorite(forSubjectID: 12)?.status, .doing)
        XCTAssertNil(try await store.favorite(forSubjectID: 99))
    }

    func testListFavoritesIsSortedByMostRecentlyUpdated() async throws {
        try await store.addOrUpdateFavorite(subjectID: 1, status: .wish)
        currentTime = Date(timeIntervalSince1970: 2_000)
        try await store.addOrUpdateFavorite(subjectID: 2, status: .doing)
        currentTime = Date(timeIntervalSince1970: 3_000)
        try await store.addOrUpdateFavorite(subjectID: 1, status: .collect)

        let favorites = try await store.listFavorites()
        XCTAssertEqual(favorites.map(\.subjectID), [1, 2])
    }

    func testListFavoritesReturnsEmptyWhenFileDoesNotExist() async throws {
        XCTAssertEqual(try await store.listFavorites(), [])
    }

    // MARK: - Delete

    func testRemoveFavoriteDeletesEntry() async throws {
        try await store.addOrUpdateFavorite(subjectID: 12, status: .doing)
        try await store.addOrUpdateFavorite(subjectID: 13, status: .wish)

        XCTAssertTrue(try await store.removeFavorite(subjectID: 12))
        XCTAssertNil(try await store.favorite(forSubjectID: 12))
        XCTAssertEqual(try await store.listFavorites().map(\.subjectID), [13])
    }

    func testRemoveMissingFavoriteReturnsFalse() async throws {
        XCTAssertFalse(try await store.removeFavorite(subjectID: 99))
    }

    // MARK: - Validation and failure handling

    func testInvalidSubjectIDThrows() async throws {
        do {
            try await store.addOrUpdateFavorite(subjectID: 0, status: .wish)
            XCTFail("Expected invalidSubjectID error")
        } catch FavoriteStoreError.invalidSubjectID(let id) {
            XCTAssertEqual(id, 0)
        }

        do {
            _ = try await store.favorite(forSubjectID: -1)
            XCTFail("Expected invalidSubjectID error")
        } catch FavoriteStoreError.invalidSubjectID(let id) {
            XCTAssertEqual(id, -1)
        }

        do {
            _ = try await store.removeFavorite(subjectID: 0)
            XCTFail("Expected invalidSubjectID error")
        } catch FavoriteStoreError.invalidSubjectID {
            // Expected.
        }
    }

    func testRatingMustBeBetweenOneAndTen() async throws {
        for invalid in [-1, 0, 11] {
            do {
                try await store.addOrUpdateFavorite(subjectID: 12, status: .wish, rating: invalid)
                XCTFail("Expected invalidRating error for \(invalid)")
            } catch FavoriteStoreError.invalidRating(let rating) {
                XCTAssertEqual(rating, invalid)
            }
        }

        try await store.addOrUpdateFavorite(subjectID: 12, status: .wish, rating: 10)
        XCTAssertEqual(try await store.favorite(forSubjectID: 12)?.rating, 10)
    }

    func testCorruptedFileThrows() async throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: fileURL)

        do {
            _ = try await store.listFavorites()
            XCTFail("Expected corruptedFile error")
        } catch FavoriteStoreError.corruptedFile(let url) {
            XCTAssertEqual(url, fileURL)
        }
    }

    // MARK: - Model helpers

    func testFavoriteStatusDisplayNames() {
        XCTAssertEqual(FavoriteStatus.wish.displayName, "想看")
        XCTAssertEqual(FavoriteStatus.doing.displayName, "在看")
        XCTAssertEqual(FavoriteStatus.collect.displayName, "看过")
        XCTAssertEqual(FavoriteStatus.onHold.displayName, "搁置")
        XCTAssertEqual(FavoriteStatus.dropped.displayName, "抛弃")
    }

    func testStatusRawValuesUseBangumiNames() {
        XCTAssertEqual(FavoriteStatus.onHold.rawValue, "on_hold")
        XCTAssertEqual(FavoriteStatus.allCases.count, 5)
    }

    func testEntryCodableRoundTrip() throws {
        let entry = FavoriteEntry(
            subjectID: 12,
            status: .onHold,
            rating: 6,
            comment: "稍后",
            createdAt: Date(timeIntervalSince1970: 1_000),
            updatedAt: Date(timeIntervalSince1970: 2_000)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let decoded = try decoder.decode(FavoriteEntry.self, from: encoder.encode(entry))
        XCTAssertEqual(decoded, entry)
        XCTAssertEqual(decoded.id, 12)
    }

    func testFavoriteFilterFiltersEntriesAndPreservesOrder() {
        let now = Date(timeIntervalSince1970: 1_000)
        let entries = [
            FavoriteEntry(subjectID: 1, status: .doing, createdAt: now, updatedAt: now),
            FavoriteEntry(subjectID: 2, status: .wish, createdAt: now, updatedAt: now),
            FavoriteEntry(subjectID: 3, status: .doing, createdAt: now, updatedAt: now),
        ]

        XCTAssertEqual(FavoriteFilter.all.displayName, "全部")
        XCTAssertEqual(FavoriteFilter.allFilters.count, 6)
        XCTAssertEqual(FavoriteFilter.all.filter(entries).map(\.subjectID), [1, 2, 3])
        XCTAssertEqual(FavoriteFilter.status(.doing).filter(entries).map(\.subjectID), [1, 3])
        XCTAssertEqual(FavoriteFilter.status(.dropped).filter(entries), [])
    }
}
