import Foundation
import zlib

/// Safety limits applied while unpacking a search source `.zip` archive.
public struct SourceZipExtractionLimits: Equatable, Sendable {
    public var maxEntryCount: Int
    public var maxSingleEntryUncompressedBytes: Int
    public var maxTotalUncompressedBytes: Int

    public static let standard = SourceZipExtractionLimits(
        maxEntryCount: 512,
        maxSingleEntryUncompressedBytes: 16 * 1024 * 1024,
        maxTotalUncompressedBytes: 64 * 1024 * 1024
    )

    public init(
        maxEntryCount: Int = 512,
        maxSingleEntryUncompressedBytes: Int = 16 * 1024 * 1024,
        maxTotalUncompressedBytes: Int = 64 * 1024 * 1024
    ) {
        self.maxEntryCount = maxEntryCount
        self.maxSingleEntryUncompressedBytes = maxSingleEntryUncompressedBytes
        self.maxTotalUncompressedBytes = maxTotalUncompressedBytes
    }
}

/// Pure-Swift in-memory ZIP archive reader using Apple's built-in `zlib`.
///
/// Supports standard Stored (method `0`) and Deflate (method `8`) entries, verifies CRC-32 checksums,
/// blocks path-traversal entries (`..`, absolute paths), and resolves files relative to the directory
/// containing `manifest.yaml` / `manifest.yml` (allowing either root-level archives or single-folder archives).
public struct SourceZipArchive: Equatable, Sendable {
    /// All extracted file entries keyed by normalized archive-relative path (e.g. `"manifest.yaml"` or `"demo/manifest.yaml"`).
    public let rawEntries: [String: Data]

    /// Directory prefix (ending in `"/"`, or `""` when at root) where `manifest.yaml` / `manifest.yml` lives.
    public let moduleRootPrefix: String

    /// Relative path (from `moduleRootPrefix`) of the manifest file (`"manifest.yaml"` or `"manifest.yml"`).
    public let manifestFileName: String

    /// Unpacks a search source `.zip` archive from raw bytes.
    public init(
        data: Data,
        limits: SourceZipExtractionLimits = .standard
    ) throws {
        let entries = try Self.extractEntries(from: data, limits: limits)
        let (prefix, manifestName) = try Self.locateManifestRoot(in: entries)
        self.rawEntries = entries
        self.moduleRootPrefix = prefix
        self.manifestFileName = manifestName
    }

    /// Unpacks a search source `.zip` archive from a local file URL.
    public init(
        fileURL: URL,
        limits: SourceZipExtractionLimits = .standard
    ) throws {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw SourceParserError.invalidZipArchive(error.localizedDescription)
        }
        try self.init(data: data, limits: limits)
    }

    /// Raw bytes of `manifest.yaml` or `manifest.yml`.
    public var manifestData: Data {
        rawEntries[moduleRootPrefix + manifestFileName] ?? Data()
    }

    /// All files inside the resolved module root, keyed by normalized path relative to `moduleRootPrefix`.
    public func moduleFiles() -> [String: Data] {
        if moduleRootPrefix.isEmpty {
            return rawEntries
        }
        var scoped: [String: Data] = [:]
        for (path, bytes) in rawEntries where path.hasPrefix(moduleRootPrefix) {
            let relative = String(path.dropFirst(moduleRootPrefix.count))
            if !relative.isEmpty {
                scoped[relative] = bytes
            }
        }
        return scoped
    }

    /// Looks up a file relative to the module root (e.g. `"icon.png"`, `"script.js"`, `"./utils/helper.js"`).
    public func data(forRelativePath path: String, baseDirectory: String = "") throws -> Data? {
        let resolved = try Self.resolveRelativePath(path, baseDirectory: baseDirectory)
        return rawEntries[moduleRootPrefix + resolved]
    }

    /// Reads a UTF-8 text file relative to the module root.
    public func utf8String(forRelativePath path: String, baseDirectory: String = "") throws -> String? {
        guard let bytes = try data(forRelativePath: path, baseDirectory: baseDirectory) else {
            return nil
        }
        guard let text = String(data: bytes, encoding: .utf8) else {
            throw SourceParserError.invalidZipArchive("File '\(path)' is not valid UTF-8.")
        }
        return text
    }

    /// Resolves a relative path (handling `./` and `../` within the module root, rejecting escapes above root).
    public static func resolveRelativePath(_ rawPath: String, baseDirectory: String = "") throws -> String {
        let unified = rawPath.replacingOccurrences(of: "\\", with: "/").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !unified.isEmpty, !unified.hasPrefix("/") else {
            throw SourceParserError.unsafeArchivePath(rawPath)
        }

        var stack: [String] = []
        if !baseDirectory.isEmpty {
            for comp in baseDirectory.split(separator: "/") where !comp.isEmpty && comp != "." {
                stack.append(String(comp))
            }
        }

        for part in unified.split(separator: "/", omittingEmptySubsequences: false) {
            if part.isEmpty || part == "." {
                continue
            }
            if part == ".." {
                guard !stack.isEmpty else {
                    throw SourceParserError.unsafeArchivePath(rawPath)
                }
                stack.removeLast()
            } else {
                stack.append(String(part))
            }
        }

        guard !stack.isEmpty else {
            throw SourceParserError.unsafeArchivePath(rawPath)
        }
        return stack.joined(separator: "/")
    }

    // MARK: - Manifest root discovery

    private static func locateManifestRoot(in entries: [String: Data]) throws -> (prefix: String, manifestName: String) {
        for candidate in ["manifest.yaml", "manifest.yml"] {
            if entries[candidate] != nil {
                return ("", candidate)
            }
        }

        // Check if files are wrapped inside a single top-level directory (`<folder>/manifest.yaml`).
        var topLevelPrefixes = Set<String>()
        for key in entries.keys {
            if let slash = key.firstIndex(of: "/") {
                topLevelPrefixes.insert(String(key[...slash]))
            } else {
                // Root-level file exists without a root manifest.
                throw SourceParserError.missingManifest
            }
        }

        if topLevelPrefixes.count == 1, let prefix = topLevelPrefixes.first {
            for candidate in ["manifest.yaml", "manifest.yml"] {
                if entries[prefix + candidate] != nil {
                    return (prefix, candidate)
                }
            }
        }

        throw SourceParserError.missingManifest
    }

    // MARK: - PKZIP extraction

    private static let eocdSignature: UInt32 = 0x06054b50
    private static let centralFileSignature: UInt32 = 0x02014b50
    private static let localFileSignature: UInt32 = 0x04034b50

    private static func extractEntries(
        from archive: Data,
        limits: SourceZipExtractionLimits
    ) throws -> [String: Data] {
        let bytes = [UInt8](archive)
        guard bytes.count >= 22 else {
            throw SourceParserError.invalidZipArchive("Archive is smaller than minimum ZIP header size.")
        }

        guard let eocdOffset = findEOCDOffset(in: bytes) else {
            throw SourceParserError.invalidZipArchive("End of Central Directory record not found.")
        }

        let totalEntries = Int(readUInt16LE(bytes, at: eocdOffset + 10))
        let centralDirSize = Int(readUInt32LE(bytes, at: eocdOffset + 12))
        let centralDirOffset = Int(readUInt32LE(bytes, at: eocdOffset + 16))

        if totalEntries > limits.maxEntryCount {
            throw SourceParserError.zipEntryLimitExceeded(
                "Entry count \(totalEntries) exceeds limit \(limits.maxEntryCount)."
            )
        }
        guard centralDirOffset >= 0,
              centralDirSize >= 0,
              centralDirOffset + centralDirSize <= bytes.count else {
            throw SourceParserError.invalidZipArchive("Central Directory bounds are out of range.")
        }

        var entries: [String: Data] = [:]
        var runningUncompressedTotal = 0
        var cursor = centralDirOffset
        let centralEnd = centralDirOffset + centralDirSize

        for _ in 0..<totalEntries {
            guard cursor + 46 <= centralEnd else {
                throw SourceParserError.invalidZipArchive("Truncated Central Directory entry.")
            }
            let sig = readUInt32LE(bytes, at: cursor)
            guard sig == centralFileSignature else {
                throw SourceParserError.invalidZipArchive("Invalid Central Directory signature.")
            }

            let flags = readUInt16LE(bytes, at: cursor + 8)
            if (flags & 0x0001) != 0 {
                throw SourceParserError.invalidZipArchive("Encrypted ZIP entries are not supported.")
            }

            let compressionMethod = readUInt16LE(bytes, at: cursor + 10)
            let expectedCRC32 = readUInt32LE(bytes, at: cursor + 16)
            let compressedSize = Int(readUInt32LE(bytes, at: cursor + 20))
            let uncompressedSize = Int(readUInt32LE(bytes, at: cursor + 24))
            let fileNameLength = Int(readUInt16LE(bytes, at: cursor + 28))
            let extraLength = Int(readUInt16LE(bytes, at: cursor + 30))
            let commentLength = Int(readUInt16LE(bytes, at: cursor + 32))
            let localHeaderOffset = Int(readUInt32LE(bytes, at: cursor + 42))

            let headerTotal = 46 + fileNameLength + extraLength + commentLength
            guard cursor + headerTotal <= centralEnd else {
                throw SourceParserError.invalidZipArchive("Central Directory variable fields exceed bounds.")
            }

            let nameSlice = bytes[(cursor + 46)..<(cursor + 46 + fileNameLength)]
            cursor += headerTotal

            guard let rawName = String(bytes: nameSlice, encoding: .utf8) ?? String(bytes: nameSlice, encoding: .isoLatin1) else {
                throw SourceParserError.invalidZipArchive("Unable to decode ZIP entry filename.")
            }

            // Skip directory entries and macOS Finder metadata files.
            if rawName.hasSuffix("/") || isIgnoredSystemMetadataPath(rawName) {
                continue
            }

            let safePath = try sanitizeArchiveEntryPath(rawName)

            if uncompressedSize < 0 || uncompressedSize > limits.maxSingleEntryUncompressedBytes {
                throw SourceParserError.zipEntryLimitExceeded(
                    "Entry '\(safePath)' size \(uncompressedSize) exceeds limit \(limits.maxSingleEntryUncompressedBytes)."
                )
            }
            runningUncompressedTotal += uncompressedSize
            if runningUncompressedTotal > limits.maxTotalUncompressedBytes {
                throw SourceParserError.zipEntryLimitExceeded(
                    "Total uncompressed size exceeds limit \(limits.maxTotalUncompressedBytes)."
                )
            }

            // Read Local File Header
            guard localHeaderOffset >= 0, localHeaderOffset + 30 <= bytes.count else {
                throw SourceParserError.invalidZipArchive("Local File Header offset out of bounds for '\(safePath)'.")
            }
            guard readUInt32LE(bytes, at: localHeaderOffset) == localFileSignature else {
                throw SourceParserError.invalidZipArchive("Invalid Local File Header signature for '\(safePath)'.")
            }
            let localNameLen = Int(readUInt16LE(bytes, at: localHeaderOffset + 26))
            let localExtraLen = Int(readUInt16LE(bytes, at: localHeaderOffset + 28))
            let dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let dataEnd = dataStart + compressedSize

            guard compressedSize >= 0, dataStart >= 0, dataEnd <= bytes.count else {
                throw SourceParserError.invalidZipArchive("Compressed payload out of range for '\(safePath)'.")
            }

            let unpacked: Data
            switch compressionMethod {
            case 0:
                guard compressedSize == uncompressedSize else {
                    throw SourceParserError.invalidZipArchive("Stored entry '\(safePath)' has mismatched compressed/uncompressed sizes.")
                }
                unpacked = Data(bytes[dataStart..<dataEnd])
            case 8:
                unpacked = try inflateRawDeflate(
                    bytes: bytes,
                    range: dataStart..<dataEnd,
                    expectedSize: uncompressedSize,
                    maxSize: limits.maxSingleEntryUncompressedBytes,
                    entryName: safePath
                )
            default:
                throw SourceParserError.invalidZipArchive(
                    "Unsupported ZIP compression method \(compressionMethod) on '\(safePath)'."
                )
            }

            guard unpacked.count == uncompressedSize else {
                throw SourceParserError.invalidZipArchive("Uncompressed size mismatch for '\(safePath)'.")
            }

            let actualCRC = computeCRC32(unpacked)
            guard actualCRC == expectedCRC32 else {
                throw SourceParserError.invalidZipArchive(
                    "CRC-32 checksum mismatch for '\(safePath)' (expected \(String(format: "%08x", expectedCRC32)), got \(String(format: "%08x", actualCRC)))."
                )
            }

            entries[safePath] = unpacked
        }

        return entries
    }

    private static func isIgnoredSystemMetadataPath(_ rawName: String) -> Bool {
        if rawName.hasPrefix("__MACOSX/") {
            return true
        }
        let lastComponent = rawName.split(separator: "/").last.map(String.init) ?? rawName
        return lastComponent == ".DS_Store"
    }

    private static func sanitizeArchiveEntryPath(_ rawName: String) throws -> String {
        if rawName.contains("\\") || rawName.hasPrefix("/") || rawName.contains("\0") {
            throw SourceParserError.unsafeArchivePath(rawName)
        }
        let parts = rawName.split(separator: "/", omittingEmptySubsequences: false)
        var cleaned: [String] = []
        for part in parts {
            if part.isEmpty || part == "." {
                throw SourceParserError.unsafeArchivePath(rawName)
            }
            if part == ".." {
                throw SourceParserError.unsafeArchivePath(rawName)
            }
            cleaned.append(String(part))
        }
        guard !cleaned.isEmpty else {
            throw SourceParserError.unsafeArchivePath(rawName)
        }
        return cleaned.joined(separator: "/")
    }

    private static func findEOCDOffset(in bytes: [UInt8]) -> Int? {
        let minOffset = max(0, bytes.count - (65_535 + 22))
        var offset = bytes.count - 22
        while offset >= minOffset {
            if readUInt32LE(bytes, at: offset) == eocdSignature {
                let commentLength = Int(readUInt16LE(bytes, at: offset + 20))
                if offset + 22 + commentLength == bytes.count {
                    return offset
                }
            }
            offset -= 1
        }
        return nil
    }

    private static func inflateRawDeflate(
        bytes: [UInt8],
        range: Range<Int>,
        expectedSize: Int,
        maxSize: Int,
        entryName: String
    ) throws -> Data {
        if expectedSize == 0 && range.isEmpty {
            return Data()
        }

        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            -MAX_WBITS,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw SourceParserError.invalidZipArchive("Failed to initialize zlib inflater for '\(entryName)'.")
        }
        defer {
            inflateEnd(&stream)
        }

        var output = Data()
        output.reserveCapacity(max(expectedSize, 256))
        let chunkSize = max(4096, min(expectedSize, 65_536))
        var chunk = [UInt8](repeating: 0, count: chunkSize)

        let compressedSlice = Array(bytes[range])
        return try compressedSlice.withUnsafeBufferPointer { inputPtr in
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: inputPtr.baseAddress)
            stream.avail_in = uInt(compressedSlice.count)

            while true {
                let status: Int32 = chunk.withUnsafeMutableBufferPointer { outPtr in
                    stream.next_out = outPtr.baseAddress
                    stream.avail_out = uInt(outPtr.count)
                    return zlib.inflate(&stream, Z_NO_FLUSH)
                }

                let produced = chunk.count - Int(stream.avail_out)
                if produced > 0 {
                    if output.count + produced > maxSize {
                        throw SourceParserError.zipEntryLimitExceeded(
                            "Inflated data for '\(entryName)' exceeded maximum allowed size \(maxSize)."
                        )
                    }
                    output.append(chunk, count: produced)
                }

                if status == Z_STREAM_END {
                    break
                }
                if status != Z_OK {
                    throw SourceParserError.invalidZipArchive(
                        "Deflate decompression failed on '\(entryName)' (zlib code \(status))."
                    )
                }
                if produced == 0 && stream.avail_in == 0 {
                    throw SourceParserError.invalidZipArchive(
                        "Unexpected end of deflated stream on '\(entryName)'."
                    )
                }
            }
            return output
        }
    }

    private static func computeCRC32(_ data: Data) -> UInt32 {
        let initial = zlib.crc32(0, nil, 0)
        return data.withUnsafeBytes { rawBuffer -> UInt32 in
            guard let base = rawBuffer.bindMemory(to: Bytef.self).baseAddress else {
                return UInt32(initial)
            }
            var crc = initial
            var remaining = data.count
            var ptr = base
            let maxChunk = Int(UInt32.max)
            while remaining > 0 {
                let step = min(remaining, maxChunk)
                crc = zlib.crc32(crc, ptr, uInt(step))
                ptr = ptr.advanced(by: step)
                remaining -= step
            }
            return UInt32(truncatingIfNeeded: crc)
        }
    }

    private static func readUInt16LE(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}
