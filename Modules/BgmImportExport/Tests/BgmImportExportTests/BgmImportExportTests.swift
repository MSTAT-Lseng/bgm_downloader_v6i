import BgmFavorite
import BgmSourceModule
import BgmSourceParser
import Foundation
import XCTest
@testable import BgmImportExport

final class BgmImportExportTests: XCTestCase {

    private var baseURL: URL!
    private var favoriteStore: FavoriteStore!
    private var sourceStore: SourceModuleStore!
    private var service: ImportExportService!

    override func setUp() async throws {
        try await super.setUp()
        baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("BgmImportExportTests-\(UUID().uuidString)", isDirectory: true)
        favoriteStore = FavoriteStore(
            fileURL: baseURL.appendingPathComponent("favorites.json", isDirectory: false)
        )
        sourceStore = SourceModuleStore(
            rootDirectoryURL: baseURL.appendingPathComponent("SourceModules", isDirectory: true),
            storageRegistry: SourceStorageRegistry(
                directoryURL: baseURL.appendingPathComponent("SourceStorage", isDirectory: true)
            )
        )
        service = ImportExportService(
            favoriteStore: favoriteStore,
            sourceModuleStore: sourceStore
        )
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: baseURL)
        service = nil
        sourceStore = nil
        favoriteStore = nil
        baseURL = nil
        try await super.tearDown()
    }

    // MARK: - Favorites merge

    func testImportKeepsLocalWhenLocalIsNewer() async throws {
        _ = try await favoriteStore.addOrUpdateFavorite(subjectID: 1, status: .wish, rating: 3)
        let fetched = try await favoriteStore.favorite(forSubjectID: 1)
        let local = try XCTUnwrap(fetched)

        let older = FavoriteEntry(
            subjectID: 1,
            status: .collect,
            rating: 9,
            comment: "imported",
            createdAt: local.createdAt,
            updatedAt: local.updatedAt.addingTimeInterval(-60)
        )
        let summary = try await favoriteStore.importFavorites([older])

        XCTAssertEqual(summary.inserted, 0)
        XCTAssertEqual(summary.overwritten, 0)
        XCTAssertEqual(summary.keptLocal, 1)
        let storedEntry = try await favoriteStore.favorite(forSubjectID: 1)
        let stored = try XCTUnwrap(storedEntry)
        XCTAssertEqual(stored.status, .wish)
        XCTAssertEqual(stored.rating, 3)
    }

    func testImportOverwritesWhenImportedIsNewer() async throws {
        _ = try await favoriteStore.addOrUpdateFavorite(subjectID: 2, status: .wish)
        let fetched = try await favoriteStore.favorite(forSubjectID: 2)
        let local = try XCTUnwrap(fetched)

        let newer = FavoriteEntry(
            subjectID: 2,
            status: .collect,
            rating: 8,
            comment: "imported",
            createdAt: local.createdAt,
            updatedAt: local.updatedAt.addingTimeInterval(60)
        )
        let summary = try await favoriteStore.importFavorites([newer])

        XCTAssertEqual(summary.overwritten, 1)
        let storedEntry = try await favoriteStore.favorite(forSubjectID: 2)
        let stored = try XCTUnwrap(storedEntry)
        XCTAssertEqual(stored.status, .collect)
        XCTAssertEqual(stored.rating, 8)
        XCTAssertEqual(stored.comment, "imported")
        XCTAssertEqual(stored.createdAt, local.createdAt)
    }

    func testImportInsertsUnknownSubjectsAndRejectsInvalidBatch() async throws {
        let valid = FavoriteEntry(
            subjectID: 3,
            status: .doing,
            createdAt: Date(timeIntervalSince1970: 10),
            updatedAt: Date(timeIntervalSince1970: 10)
        )
        let summary = try await favoriteStore.importFavorites([valid])
        XCTAssertEqual(summary.inserted, 1)

        let invalid = FavoriteEntry(
            subjectID: 4,
            status: .doing,
            rating: 42,
            createdAt: Date(timeIntervalSince1970: 20),
            updatedAt: Date(timeIntervalSince1970: 20)
        )
        do {
            _ = try await favoriteStore.importFavorites([invalid])
            XCTFail("Expected invalidRating")
        } catch let error as FavoriteStoreError {
            guard case .invalidRating = error else {
                return XCTFail("Unexpected error \(error)")
            }
        }
        let missing = try await favoriteStore.favorite(forSubjectID: 4)
        XCTAssertNil(missing)
    }

    // MARK: - Full archive round trip

    func testExportThenImportRestoresFavoritesAndSources() async throws {
        _ = try await favoriteStore.addOrUpdateFavorite(subjectID: 11, status: .collect, rating: 7)
        _ = try await favoriteStore.addOrUpdateFavorite(subjectID: 12, status: .onHold, comment: "备注")
        let zip = try Self.makeUnsignedSourceZip(
            packageName: "com.example.alpha",
            name: "Alpha 源",
            versionName: "1.0.0",
            versionCode: 1
        )
        _ = try await sourceStore.installOrUpdate(zipData: zip)

        let archiveURL = try await service.exportArchive(to: baseURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: archiveURL.path))

        // Import the same archive again into the same device: nothing should change.
        let secondResult = try await service.importPayload(from: archiveURL)
        XCTAssertEqual(secondResult.payloadKind, .fullArchive)
        if case .imported(let summary) = secondResult.favorites {
            XCTAssertEqual(summary.inserted, 0)
            XCTAssertEqual(summary.overwritten, 0)
            XCTAssertEqual(summary.keptLocal, 2)
        } else {
            XCTFail("Expected .imported favorites, got \(secondResult.favorites)")
        }
        XCTAssertEqual(secondResult.sources.count, 1)
        if case .skippedUpToDate = secondResult.sources[0] {
        } else {
            XCTFail("Expected same version to be skipped, got \(secondResult.sources[0])")
        }

        // Import into a clean device: everything is restored.
        let freshBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("BgmImportExportTests-fresh-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: freshBase) }
        let freshFavorites = FavoriteStore(
            fileURL: freshBase.appendingPathComponent("favorites.json", isDirectory: false)
        )
        let freshSources = SourceModuleStore(
            rootDirectoryURL: freshBase.appendingPathComponent("SourceModules", isDirectory: true),
            storageRegistry: SourceStorageRegistry(
                directoryURL: freshBase.appendingPathComponent("SourceStorage", isDirectory: true)
            )
        )
        let freshService = ImportExportService(
            favoriteStore: freshFavorites,
            sourceModuleStore: freshSources
        )

        let result = try await freshService.importPayload(from: archiveURL)
        XCTAssertEqual(result.payloadKind, .fullArchive)
        if case .imported(let summary) = result.favorites {
            XCTAssertEqual(summary.inserted, 2)
        } else {
            XCTFail("Expected .imported favorites, got \(result.favorites)")
        }
        XCTAssertEqual(result.sources.count, 1)
        if case .installed(let name, let versionName) = result.sources[0] {
            XCTAssertEqual(name, "Alpha 源")
            XCTAssertEqual(versionName, "1.0.0")
        } else {
            XCTFail("Expected .installed, got \(result.sources[0])")
        }

        let restoredFavorites = try await freshFavorites.listFavorites()
        XCTAssertEqual(Set(restoredFavorites.map(\.subjectID)), [11, 12])
        let restoredSources = try await freshSources.listSources()
        XCTAssertEqual(restoredSources.map(\.packageName), ["com.example.alpha"])
    }

    func testImportUpgradesOlderInstalledSourceAndRestoresState() async throws {
        let v1 = try Self.makeUnsignedSourceZip(
            packageName: "com.example.beta",
            name: "Beta 源",
            versionName: "1.0.0",
            versionCode: 1
        )
        _ = try await sourceStore.installOrUpdate(zipData: v1)
        _ = try await sourceStore.setEnabled(false, forPackageName: "com.example.beta")

        // Build an archive on another device that carries v2 of the same package.
        let otherBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("BgmImportExportTests-other-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: otherBase) }
        let otherSources = SourceModuleStore(
            rootDirectoryURL: otherBase.appendingPathComponent("SourceModules", isDirectory: true),
            storageRegistry: SourceStorageRegistry(
                directoryURL: otherBase.appendingPathComponent("SourceStorage", isDirectory: true)
            )
        )
        let v2 = try Self.makeUnsignedSourceZip(
            packageName: "com.example.beta",
            name: "Beta 源",
            versionName: "2.0.0",
            versionCode: 2
        )
        _ = try await otherSources.installOrUpdate(zipData: v2)
        let otherService = ImportExportService(
            favoriteStore: FavoriteStore(
                fileURL: otherBase.appendingPathComponent("favorites.json", isDirectory: false)
            ),
            sourceModuleStore: otherSources
        )
        let archiveURL = try await otherService.exportArchive(to: otherBase)

        let result = try await service.importPayload(from: archiveURL)
        guard case .updated(let name, let previousVersionName, let versionName) = result.sources[0] else {
            return XCTFail("Expected .updated, got \(result.sources[0])")
        }
        XCTAssertEqual(name, "Beta 源")
        XCTAssertEqual(previousVersionName, "1.0.0")
        XCTAssertEqual(versionName, "2.0.0")

        let fetched = try await sourceStore.source(forPackageName: "com.example.beta")
        let record = try XCTUnwrap(fetched)
        XCTAssertEqual(record.versionCode, 2)
        // The exported enable state is restored, so the source is enabled again.
        XCTAssertTrue(record.isEnabled)
    }

    // MARK: - Standalone payloads

    func testImportStandaloneFavoritesFile() async throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let payload = try encoder.encode([
            FavoriteEntry(
                subjectID: 21,
                status: .dropped,
                rating: 5,
                createdAt: Date(timeIntervalSince1970: 100),
                updatedAt: Date(timeIntervalSince1970: 100)
            ),
        ])
        let fileURL = baseURL.appendingPathComponent("favorites.json", isDirectory: false)
        try payload.write(to: fileURL)

        let result = try await service.importPayload(from: fileURL)
        XCTAssertEqual(result.payloadKind, .favoritesFile)
        if case .imported(let summary) = result.favorites {
            XCTAssertEqual(summary.inserted, 1)
        } else {
            XCTFail("Expected .imported, got \(result.favorites)")
        }
        let imported = try await favoriteStore.favorite(forSubjectID: 21)
        XCTAssertNotNil(imported)
    }

    func testImportStandaloneSourceZip() async throws {
        let zip = try Self.makeUnsignedSourceZip(
            packageName: "com.example.gamma",
            name: "Gamma 源",
            versionName: "3.1.0",
            versionCode: 31
        )
        let fileURL = baseURL.appendingPathComponent("gamma.zip", isDirectory: false)
        try zip.write(to: fileURL)

        let result = try await service.importPayload(from: fileURL)
        XCTAssertEqual(result.payloadKind, .searchSourceArchive)
        guard case .installed(let name, let versionName) = result.sources[0] else {
            return XCTFail("Expected .installed, got \(result.sources[0])")
        }
        XCTAssertEqual(name, "Gamma 源")
        XCTAssertEqual(versionName, "3.1.0")
    }

    func testImportRejectsUnrelatedFile() async throws {
        let fileURL = baseURL.appendingPathComponent("notes.txt", isDirectory: false)
        try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: fileURL)

        do {
            _ = try await service.importPayload(from: fileURL)
            XCTFail("Expected unsupportedPayload")
        } catch let error as ImportExportError {
            guard case .unsupportedPayload = error else {
                return XCTFail("Unexpected error \(error)")
            }
        }
    }

    func testImportReportsFailureForBrokenSourcePackage() async throws {
        // A valid ZIP that is not a source package must be reported as a source failure, not a crash.
        let fileURL = baseURL.appendingPathComponent("broken.zip", isDirectory: false)
        try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
        let archive = try ImportExportZip.makeArchive(
            entries: [ImportExportZipEntry(path: "readme.txt", data: Data("not a source".utf8))],
            modificationDate: Date(timeIntervalSince1970: 0)
        )
        try archive.write(to: fileURL)

        let result = try await service.importPayload(from: fileURL)
        XCTAssertEqual(result.payloadKind, .searchSourceArchive)
        XCTAssertTrue(result.sources[0].isFailure)
        XCTAssertTrue(result.hasFailures)
    }

    // MARK: - Helpers

    private static func makeUnsignedSourceZip(
        packageName: String,
        name: String,
        versionName: String,
        versionCode: Int
    ) throws -> Data {
        let manifest = """
        name: "\(name)"
        packageName: "\(packageName)"
        versionName: "\(versionName)"
        versionCode: \(versionCode)
        compatibleParserVersion: "^1.0.0"
        developer: "Dev"
        features:
          search:
            supportsNativeSearch: false
            request:
              url: "https://example.com/search"
              method: GET
              keywordParam: q
        """
        return try ImportExportZip.makeArchive(
            entries: [ImportExportZipEntry(path: "manifest.yaml", data: Data(manifest.utf8))],
            modificationDate: Date(timeIntervalSince1970: 0)
        )
    }
}
