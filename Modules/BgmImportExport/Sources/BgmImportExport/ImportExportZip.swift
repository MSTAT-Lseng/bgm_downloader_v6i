// BgmImportExport
// Minimal in-memory ZIP reader/writer built on ZIPFoundation.

import Foundation
import ZIPFoundation

/// Safety limits applied while reading an untrusted import/export archive.
struct ImportExportZipLimits: Equatable, Sendable {
    var maxEntryCount: Int
    var maxSingleEntryUncompressedBytes: Int
    var maxTotalUncompressedBytes: Int

    static let standard = ImportExportZipLimits(
        maxEntryCount: 2048,
        maxSingleEntryUncompressedBytes: 64 * 1024 * 1024,
        maxTotalUncompressedBytes: 256 * 1024 * 1024
    )
}

/// One file to be written into an export archive.
struct ImportExportZipEntry {
    let path: String
    let data: Data
}

enum ImportExportZip {
    /// Local file header signature prefix every ZIP archive with entries starts with.
    private static let localFileHeaderSignature: [UInt8] = [0x50, 0x4B, 0x03, 0x04]

    /// Cheap check for whether `data` may contain a ZIP archive.
    ///
    /// Used so an unrelated file is reported as unrecognised instead of as a broken source package.
    static func looksLikeArchive(_ data: Data) -> Bool {
        let prefix = [UInt8](data.prefix(localFileHeaderSignature.count))
        return prefix == localFileHeaderSignature
    }

    /// Builds a `.zip` archive containing `entries`.
    ///
    /// Entries are staged as real files and packed with `FileManager.zipItem`, which keeps the
    /// produced archive readable by standard desktop tools after unpacking.
    static func makeArchive(entries: [ImportExportZipEntry], modificationDate: Date) throws -> Data {
        let fileManager = FileManager.default
        let stagingURL = fileManager.temporaryDirectory
            .appendingPathComponent("BgmImportExport-staging-\(UUID().uuidString)", isDirectory: true)
        let destinationURL = fileManager.temporaryDirectory
            .appendingPathComponent("BgmImportExport-archive-\(UUID().uuidString).zip", isDirectory: false)
        defer {
            try? fileManager.removeItem(at: stagingURL)
            try? fileManager.removeItem(at: destinationURL)
        }

        do {
            try fileManager.createDirectory(at: stagingURL, withIntermediateDirectories: true)
        } catch {
            throw ImportExportError.exportFailed("创建临时目录失败：\(error.localizedDescription)")
        }

        for entry in entries {
            let fileURL = stagingURL.appendingPathComponent(entry.path, isDirectory: false)
            do {
                try fileManager.createDirectory(
                    at: fileURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try entry.data.write(to: fileURL, options: .atomic)
                try fileManager.setAttributes(
                    [.modificationDate: modificationDate],
                    ofItemAtPath: fileURL.path
                )
            } catch {
                throw ImportExportError.exportFailed("写入条目“\(entry.path)”失败：\(error.localizedDescription)")
            }
        }

        do {
            try fileManager.zipItem(
                at: stagingURL,
                to: destinationURL,
                shouldKeepParent: false,
                compressionMethod: .deflate
            )
            return try Data(contentsOf: destinationURL)
        } catch {
            throw ImportExportError.exportFailed(error.localizedDescription)
        }
    }

    /// Reads every regular file of an in-memory `.zip` archive keyed by its normalized path.
    static func readArchive(
        data: Data,
        limits: ImportExportZipLimits = .standard
    ) throws -> [String: Data] {
        let archive: Archive
        do {
            archive = try Archive(data: data, accessMode: .read)
        } catch {
            throw ImportExportError.unreadableArchive(error.localizedDescription)
        }

        var files: [String: Data] = [:]
        var entryCount = 0
        var totalBytes = 0

        for entry in archive {
            entryCount += 1
            if entryCount > limits.maxEntryCount {
                throw ImportExportError.unreadableArchive("压缩包内文件数量超出上限 \(limits.maxEntryCount)。")
            }
            guard entry.type == .file else { continue }

            let rawPath = entry.path
            if isIgnoredMetadataPath(rawPath) { continue }
            let path = try normalizePath(rawPath)

            guard entry.uncompressedSize <= UInt64(limits.maxSingleEntryUncompressedBytes) else {
                throw ImportExportError.unreadableArchive(
                    "条目“\(path)”大小超出上限 \(limits.maxSingleEntryUncompressedBytes) 字节。"
                )
            }

            var payload = Data()
            let checksum: CRC32
            do {
                checksum = try archive.extract(entry) { chunk in
                    payload.append(chunk)
                    if payload.count > limits.maxSingleEntryUncompressedBytes {
                        throw ImportExportError.unreadableArchive(
                            "条目“\(path)”解压后大小超出上限 \(limits.maxSingleEntryUncompressedBytes) 字节。"
                        )
                    }
                }
            } catch let error as ImportExportError {
                throw error
            } catch {
                throw ImportExportError.unreadableArchive("读取条目“\(path)”失败：\(error.localizedDescription)")
            }

            guard checksum == entry.checksum else {
                throw ImportExportError.unreadableArchive("条目“\(path)”校验和不一致。")
            }

            totalBytes += payload.count
            if totalBytes > limits.maxTotalUncompressedBytes {
                throw ImportExportError.unreadableArchive(
                    "压缩包解压后总大小超出上限 \(limits.maxTotalUncompressedBytes) 字节。"
                )
            }
            files[path] = payload
        }

        return files
    }

    /// Locates `manifestFileName` at the archive root, or inside a single wrapping top-level directory.
    ///
    /// - Returns: The resolved archive path of the manifest, or `nil` when the archive is not an import/export archive.
    static func locateManifestPath(in files: [String: Data], manifestFileName: String) -> String? {
        if files[manifestFileName] != nil {
            return manifestFileName
        }

        var topLevelPrefixes = Set<String>()
        for key in files.keys {
            guard let slash = key.firstIndex(of: "/") else {
                // A root-level file without a root manifest rules out the single-folder layout.
                return nil
            }
            topLevelPrefixes.insert(String(key[...slash]))
        }
        guard topLevelPrefixes.count == 1, let prefix = topLevelPrefixes.first else {
            return nil
        }
        let candidate = prefix + manifestFileName
        return files[candidate] != nil ? candidate : nil
    }

    // MARK: - Path helpers

    private static func isIgnoredMetadataPath(_ rawPath: String) -> Bool {
        if rawPath.hasPrefix("__MACOSX/") {
            return true
        }
        let lastComponent = rawPath.split(separator: "/").last.map(String.init) ?? rawPath
        return lastComponent == ".DS_Store"
    }

    private static func normalizePath(_ rawPath: String) throws -> String {
        let unified = rawPath.replacingOccurrences(of: "\\", with: "/")
        guard !unified.hasPrefix("/"), !unified.contains("\0") else {
            throw ImportExportError.unreadableArchive("压缩包包含不安全的路径：\(rawPath)")
        }

        var components: [String] = []
        for part in unified.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." { continue }
            if part == ".." {
                throw ImportExportError.unreadableArchive("压缩包包含不安全的路径：\(rawPath)")
            }
            components.append(String(part))
        }
        guard !components.isEmpty else {
            throw ImportExportError.unreadableArchive("压缩包包含空路径条目。")
        }
        return components.joined(separator: "/")
    }
}
