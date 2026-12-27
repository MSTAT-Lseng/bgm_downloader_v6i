import BgmSourceParser
import CryptoKit
import Foundation
import XCTest
import zlib
@testable import BgmSourceModule

final class BgmSourceModuleTests: XCTestCase {

    func testInstallReorderToggleStorageAndUninstall() async throws {
        let tempBase = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        let storageRegistry = SourceStorageRegistry(
            directoryURL: tempBase.appendingPathComponent("Storage", isDirectory: true)
        )
        let store = SourceModuleStore(
            rootDirectoryURL: tempBase.appendingPathComponent("Modules", isDirectory: true),
            storageRegistry: storageRegistry
        )

        let zipA = try Self.makeUnsignedZip(
            packageName: "com.example.alpha",
            name: "Alpha 源",
            versionName: "1.0.0",
            versionCode: 1,
            iconBytes: Data([0x89, 0x50, 0x4E, 0x47])
        )
        let zipB = try Self.makeUnsignedZip(
            packageName: "com.example.beta",
            name: "Beta 源",
            versionName: "2.0.0",
            versionCode: 2,
            iconBytes: nil
        )

        let outcomeA = try await store.installOrUpdate(zipData: zipA)
        guard case .installed(let recordA) = outcomeA else {
            return XCTFail("Expected .installed for Alpha")
        }
        XCTAssertEqual(recordA.sortOrder, 0)
        XCTAssertTrue(recordA.isEnabled)
        let savedIcon = try await store.localIconData(forPackageName: "com.example.alpha")
        XCTAssertEqual(savedIcon, Data([0x89, 0x50, 0x4E, 0x47]))

        _ = try await store.installOrUpdate(zipData: zipB)

        // Reorder Beta ahead of Alpha
        let reordered = try await store.moveSource(from: 1, to: 0)
        XCTAssertEqual(reordered.map(\.packageName), ["com.example.beta", "com.example.alpha"])
        XCTAssertEqual(reordered.map(\.sortOrder), [0, 1])

        // Disable Beta -> only Alpha should appear in enabled list
        _ = try await store.setEnabled(false, forPackageName: "com.example.beta")
        let enabledOnly = try await store.listSources(onlyEnabled: true)
        XCTAssertEqual(enabledOnly.map(\.packageName), ["com.example.alpha"])

        // Write persistent data, cookies, and headless WebView authorization for Alpha, verify usage summary & cleanup
        let alphaPersistent = try storageRegistry.store(forPackageName: "com.example.alpha")
        try alphaPersistent.setValue(.string("token_xyz"), forKey: "auth")
        try alphaPersistent.upsertCookie(SourceStoredCookie(name: "sid", value: "123", domain: "example.com"))
        try alphaPersistent.setHeadlessWebViewAuthorization(.denied)

        let usageBeforeClear = try await store.storageUsage(forPackageName: "com.example.alpha")
        XCTAssertEqual(usageBeforeClear.keyCount, 1)
        XCTAssertEqual(usageBeforeClear.cookieCount, 1)
        XCTAssertTrue(usageBeforeClear.hasHeadlessWebViewAuthorization)

        try await store.clearPersistentData(forPackageName: "com.example.alpha")
        let usageAfterClear = try await store.storageUsage(forPackageName: "com.example.alpha")
        XCTAssertTrue(usageAfterClear.isEmpty)
        XCTAssertEqual(alphaPersistent.headlessWebViewAuthorization(), .notDetermined)

        // Re-populate data and authorization, then uninstall Alpha -> record, storage, and auth must be removed
        try alphaPersistent.setValue(.int(42), forKey: "temp")
        try alphaPersistent.setHeadlessWebViewAuthorization(.allowed)
        let removed = try await store.uninstall(packageName: "com.example.alpha")
        XCTAssertTrue(removed)

        let remaining = try await store.listSources()
        XCTAssertEqual(remaining.map(\.packageName), ["com.example.beta"])
        XCTAssertEqual(remaining.first?.sortOrder, 0)
        let freshAlphaStore = try storageRegistry.store(forPackageName: "com.example.alpha")
        XCTAssertTrue(freshAlphaStore.keys().isEmpty)
        XCTAssertEqual(freshAlphaStore.headlessWebViewAuthorization(), .notDetermined)
    }

    func testSignedRemoteYAMLUpdateCheckAndUpgradePreservesState() async throws {
        let tempBase = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        let storageRegistry = SourceStorageRegistry(
            directoryURL: tempBase.appendingPathComponent("Storage", isDirectory: true)
        )
        let store = SourceModuleStore(
            rootDirectoryURL: tempBase.appendingPathComponent("Modules", isDirectory: true),
            storageRegistry: storageRegistry
        )

        let publisherKey = Curve25519.Signing.PrivateKey()
        let v1Zip = try Self.makeSignedZip(
            packageName: "com.example.updatable",
            versionName: "1.0.0",
            versionCode: 1,
            updateURL: "https://example.com/modules/updatable/update.yaml",
            privateKey: publisherKey
        )
        let v2Zip = try Self.makeSignedZip(
            packageName: "com.example.updatable",
            versionName: "1.1.0",
            versionCode: 2,
            updateURL: "https://example.com/modules/updatable/update.yaml",
            privateKey: publisherKey
        )

        _ = try await store.installOrUpdate(zipData: v1Zip)
        _ = try await store.setEnabled(false, forPackageName: "com.example.updatable")

        // Seed persistent storage that must survive upgrading to v2
        let persistent = try storageRegistry.store(forPackageName: "com.example.updatable")
        try persistent.setValue(.string("keep_me"), forKey: "session")

        // Same version re-import must fail with alreadyInstalledSameOrNewer
        do {
            _ = try await store.installOrUpdate(zipData: v1Zip)
            XCTFail("Expected alreadyInstalledSameOrNewer error")
        } catch let error as SourceModuleError {
            guard case .alreadyInstalledSameOrNewer = error else {
                return XCTFail("Unexpected error \(error)")
            }
        }

        let v2Sha256 = SHA256.hash(data: v2Zip).map { String(format: "%02x", $0) }.joined()
        let updateYAML = """
        packageName: "com.example.updatable"
        versionName: "1.1.0"
        versionCode: 2
        downloadUrl: "./releases/updatable-v1.1.0.zip"
        compatibleParserVersion: "^1.0.0"
        sha256: "\(v2Sha256)"
        changelog: |-
          - 修复播放链接提取逻辑
        """

        let client = SourceUpdateClient { request in
            let url = request.url!
            let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if url.path.hasSuffix("update.yaml") {
                return (Data(updateYAML.utf8), http)
            }
            if url.path == "/modules/updatable/releases/updatable-v1.1.0.zip" {
                return (v2Zip, http)
            }
            throw SourceModuleError.networkFailure("Unexpected URL \(url)")
        }

        let fetchedV1 = try await store.source(forPackageName: "com.example.updatable")
        let installedV1 = try XCTUnwrap(fetchedV1)
        let checkResult = try await client.checkForUpdate(for: installedV1)
        guard case .updateAvailable(_, let remoteManifest) = checkResult else {
            return XCTFail("Expected .updateAvailable, got \(checkResult)")
        }
        XCTAssertEqual(remoteManifest.versionName, "1.1.0")
        XCTAssertEqual(remoteManifest.changelog, "- 修复播放链接提取逻辑")
        XCTAssertEqual(
            remoteManifest.downloadURL.absoluteString,
            "https://example.com/modules/updatable/releases/updatable-v1.1.0.zip"
        )

        let updateOutcome = try await client.performUpdate(
            for: "com.example.updatable",
            using: remoteManifest,
            in: store
        )
        guard case .updated(let prevName, let prevCode, let updatedRecord) = updateOutcome else {
            return XCTFail("Expected .updated outcome")
        }
        XCTAssertEqual(prevName, "1.0.0")
        XCTAssertEqual(prevCode, 1)
        XCTAssertEqual(updatedRecord.versionName, "1.1.0")
        XCTAssertEqual(updatedRecord.versionCode, 2)
        // `isEnabled` and persistent storage must be preserved across updates
        XCTAssertFalse(updatedRecord.isEnabled)
        XCTAssertEqual(persistent.value(forKey: "session")?.stringValue, "keep_me")
    }

    // MARK: - Helpers

    private static func makeUnsignedZip(
        packageName: String,
        name: String,
        versionName: String,
        versionCode: Int,
        iconBytes: Data?
    ) throws -> Data {
        let iconLine = (iconBytes != nil) ? "icon: \"icon.png\"\n" : ""
        let yaml = """
        name: "\(name)"
        \(iconLine)packageName: "\(packageName)"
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
        var files: [String: Data] = ["manifest.yaml": Data(yaml.utf8)]
        if let iconBytes {
            files["icon.png"] = iconBytes
        }
        return makeStoredZip(entries: files)
    }

    private static func makeSignedZip(
        packageName: String,
        versionName: String,
        versionCode: Int,
        updateURL: String,
        privateKey: Curve25519.Signing.PrivateKey
    ) throws -> Data {
        let pubB64 = privateKey.publicKey.rawRepresentation.base64EncodedString()
        let yaml = """
        name: "可更新签名源"
        packageName: "\(packageName)"
        versionName: "\(versionName)"
        versionCode: \(versionCode)
        compatibleParserVersion: "^1.0.0"
        developer: "Signer"
        signature: "ed25519:\(pubB64)"
        updateUrl: "\(updateURL)"
        features:
          search:
            supportsNativeSearch: false
            request:
              url: "https://example.com/search"
              method: GET
              keywordParam: q
        """
        let manifestBytes = Data(yaml.utf8)
        let digest = SHA256.hash(data: manifestBytes).map { String(format: "%02x", $0) }.joined()
        let payload = Data("manifest.yaml\t\(digest)\n".utf8)
        let sigB64 = try privateKey.signature(for: payload).base64EncodedString()

        return makeStoredZip(entries: [
            "manifest.yaml": manifestBytes,
            "SIGNATURE": Data(sigB64.utf8),
        ])
    }

    private static func makeStoredZip(entries: [String: Data]) -> Data {
        struct Record {
            let nameBytes: [UInt8]
            let crc: UInt32
            let size: UInt32
            let offset: UInt32
        }

        var out = Data()
        var records: [Record] = []

        for path in entries.keys.sorted() {
            let raw = entries[path]!
            let crc = computeCRC(raw)
            let nameBytes = [UInt8](path.utf8)
            let offset = UInt32(out.count)

            appendU32(0x04034b50, to: &out)
            appendU16(20, to: &out)
            appendU16(0, to: &out)
            appendU16(0, to: &out) // Stored (method 0)
            appendU16(0, to: &out)
            appendU16(0, to: &out)
            appendU32(crc, to: &out)
            appendU32(UInt32(raw.count), to: &out)
            appendU32(UInt32(raw.count), to: &out)
            appendU16(UInt16(nameBytes.count), to: &out)
            appendU16(0, to: &out)
            out.append(contentsOf: nameBytes)
            out.append(raw)

            records.append(Record(nameBytes: nameBytes, crc: crc, size: UInt32(raw.count), offset: offset))
        }

        let centralOffset = UInt32(out.count)
        for rec in records {
            appendU32(0x02014b50, to: &out)
            appendU16(20, to: &out)
            appendU16(20, to: &out)
            appendU16(0, to: &out)
            appendU16(0, to: &out)
            appendU16(0, to: &out)
            appendU16(0, to: &out)
            appendU32(rec.crc, to: &out)
            appendU32(rec.size, to: &out)
            appendU32(rec.size, to: &out)
            appendU16(UInt16(rec.nameBytes.count), to: &out)
            appendU16(0, to: &out)
            appendU16(0, to: &out)
            appendU16(0, to: &out)
            appendU16(0, to: &out)
            appendU32(0, to: &out)
            appendU32(rec.offset, to: &out)
            out.append(contentsOf: rec.nameBytes)
        }
        let centralSize = UInt32(out.count) - centralOffset

        appendU32(0x06054b50, to: &out)
        appendU16(0, to: &out)
        appendU16(0, to: &out)
        appendU16(UInt16(records.count), to: &out)
        appendU16(UInt16(records.count), to: &out)
        appendU32(centralSize, to: &out)
        appendU32(centralOffset, to: &out)
        appendU16(0, to: &out)
        return out
    }

    private static func computeCRC(_ data: Data) -> UInt32 {
        let initial = zlib.crc32(0, nil, 0)
        return data.withUnsafeBytes { buf in
            guard let base = buf.bindMemory(to: Bytef.self).baseAddress else { return UInt32(initial) }
            return UInt32(truncatingIfNeeded: zlib.crc32(initial, base, uInt(data.count)))
        }
    }

    private static func appendU16(_ val: UInt16, to data: inout Data) {
        data.append(UInt8(val & 0xFF))
        data.append(UInt8((val >> 8) & 0xFF))
    }

    private static func appendU32(_ val: UInt32, to data: inout Data) {
        data.append(UInt8(val & 0xFF))
        data.append(UInt8((val >> 8) & 0xFF))
        data.append(UInt8((val >> 16) & 0xFF))
        data.append(UInt8((val >> 24) & 0xFF))
    }
}
