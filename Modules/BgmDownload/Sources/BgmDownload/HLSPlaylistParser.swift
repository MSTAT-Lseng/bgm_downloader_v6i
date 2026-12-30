// BgmDownload
// Pure-Swift RFC 8216 HLS playlist parser supporting master and media playlists.

import Foundation

struct HLSByteRange: Equatable, Sendable {
    let length: Int64
    let offset: Int64?
}

struct HLSKey: Equatable, Sendable {
    enum Method: String, Equatable, Sendable {
        case none = "NONE"
        case aes128 = "AES-128"
    }

    let method: Method
    let uri: URL?
    let explicitIV: Data?

    /// Returns the 16-byte initialization vector for `sequenceNumber`.
    /// When the playlist omits `IV`, RFC 8216 defines it as the big-endian media sequence number.
    func resolvedIV(for sequenceNumber: UInt64) -> Data {
        if let explicitIV, explicitIV.count == 16 {
            return explicitIV
        }
        var bytes = [UInt8](repeating: 0, count: 16)
        var bigEndian = sequenceNumber.bigEndian
        withUnsafeBytes(of: &bigEndian) { raw in
            for idx in 0..<8 {
                bytes[8 + idx] = raw[idx]
            }
        }
        return Data(bytes)
    }
}

struct HLSInitMap: Equatable, Sendable {
    let uri: URL
    let byteRange: HLSByteRange?
}

struct HLSSegment: Equatable, Sendable {
    let uri: URL
    let sequenceNumber: UInt64
    let duration: Double
    let key: HLSKey?
    let byteRange: HLSByteRange?
    let hasDiscontinuity: Bool
    let initMap: HLSInitMap?
}

struct HLSMasterVariant: Equatable, Sendable {
    let uri: URL
    let bandwidth: Int
}

enum HLSParsedPlaylist: Equatable, Sendable {
    case master(variants: [HLSMasterVariant])
    case media(segments: [HLSSegment], initMap: HLSInitMap?)
}

enum HLSPlaylistParser {
    /// Returns `true` when the leading bytes start with `#EXTM3U` (ignoring an optional UTF-8 BOM and whitespace).
    static func isPlaylist(data: Data) -> Bool {
        let prefixCount = min(data.count, 512)
        guard prefixCount >= 7 else { return false }
        var bytes = Array(data.prefix(prefixCount))
        if bytes.count >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF {
            bytes.removeFirst(3)
        }
        guard let text = String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) else {
            return false
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#EXTM3U")
    }

    static func parse(text: String, baseURL: URL) throws -> HLSParsedPlaylist {
        var cleaned = text
        if cleaned.hasPrefix("\u{FEFF}") {
            cleaned.removeFirst()
        }
        let lines = cleaned
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        guard let firstNonEmpty = lines.first(where: { !$0.isEmpty }),
              firstNonEmpty.hasPrefix("#EXTM3U") else {
            throw DownloadError.invalidPlaylist("缺少 #EXTM3U 文件头")
        }

        if lines.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF:") }) {
            return try parseMaster(lines: lines, baseURL: baseURL)
        }
        return try parseMedia(lines: lines, baseURL: baseURL)
    }

    // MARK: - Master Playlist

    private static func parseMaster(lines: [String], baseURL: URL) throws -> HLSParsedPlaylist {
        var variants: [HLSMasterVariant] = []
        var pendingBandwidth: Int?

        for line in lines where !line.isEmpty {
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                let attrs = parseAttributeList(String(line.dropFirst("#EXT-X-STREAM-INF:".count)))
                let bwString = attrs["BANDWIDTH"] ?? attrs["AVERAGE-BANDWIDTH"] ?? "0"
                pendingBandwidth = Int(bwString) ?? 0
            } else if line.hasPrefix("#") {
                continue
            } else if let bandwidth = pendingBandwidth {
                if let url = resolveURL(line, baseURL: baseURL) {
                    variants.append(HLSMasterVariant(uri: url, bandwidth: bandwidth))
                }
                pendingBandwidth = nil
            }
        }

        guard !variants.isEmpty else {
            throw DownloadError.invalidPlaylist("主播放列表未包含可用清晰度地址")
        }
        return .master(variants: variants)
    }

    // MARK: - Media Playlist

    private static func parseMedia(lines: [String], baseURL: URL) throws -> HLSParsedPlaylist {
        let hasEndList = lines.contains { $0 == "#EXT-X-ENDLIST" || $0.hasPrefix("#EXT-X-ENDLIST ") }
        guard hasEndList else {
            throw DownloadError.liveStreamUnsupported
        }

        var sequenceNumber: UInt64 = 0
        var currentKey: HLSKey?
        var currentInitMap: HLSInitMap?
        var firstInitMap: HLSInitMap?
        var pendingDuration: Double?
        var pendingByteRange: HLSByteRange?
        var pendingDiscontinuity = false
        var lastByteRangeEnd: Int64 = 0
        var segments: [HLSSegment] = []

        for line in lines where !line.isEmpty {
            if line.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") {
                let raw = String(line.dropFirst("#EXT-X-MEDIA-SEQUENCE:".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                sequenceNumber = UInt64(raw) ?? 0
            } else if line.hasPrefix("#EXT-X-KEY:") {
                let attrs = parseAttributeList(String(line.dropFirst("#EXT-X-KEY:".count)))
                guard let rawMethod = attrs["METHOD"]?.uppercased() else {
                    throw DownloadError.invalidPlaylist("#EXT-X-KEY 缺少 METHOD")
                }
                if rawMethod == "NONE" {
                    currentKey = nil
                } else if rawMethod == "AES-128" {
                    guard let uriString = attrs["URI"],
                          let keyURL = resolveURL(uriString, baseURL: baseURL) else {
                        throw DownloadError.invalidPlaylist("#EXT-X-KEY 缺少有效 URI")
                    }
                    let explicitIV: Data?
                    if let rawIV = attrs["IV"] {
                        guard let parsedIV = parseHexIV(rawIV) else {
                            throw DownloadError.invalidPlaylist("#EXT-X-KEY IV 格式无效")
                        }
                        explicitIV = parsedIV
                    } else {
                        explicitIV = nil
                    }
                    currentKey = HLSKey(method: .aes128, uri: keyURL, explicitIV: explicitIV)
                } else {
                    throw DownloadError.unsupportedDRM(rawMethod)
                }
            } else if line.hasPrefix("#EXT-X-MAP:") {
                let attrs = parseAttributeList(String(line.dropFirst("#EXT-X-MAP:".count)))
                guard let uriString = attrs["URI"],
                      let mapURL = resolveURL(uriString, baseURL: baseURL) else {
                    throw DownloadError.invalidPlaylist("#EXT-X-MAP 缺少有效 URI")
                }
                let byteRange = attrs["BYTERANGE"].flatMap { parseByteRange($0) }
                let map = HLSInitMap(uri: mapURL, byteRange: byteRange)
                currentInitMap = map
                if firstInitMap == nil {
                    firstInitMap = map
                }
            } else if line.hasPrefix("#EXT-X-BYTERANGE:") {
                let raw = String(line.dropFirst("#EXT-X-BYTERANGE:".count))
                if let range = parseByteRange(raw) {
                    let resolvedOffset = range.offset ?? lastByteRangeEnd
                    pendingByteRange = HLSByteRange(length: range.length, offset: resolvedOffset)
                    lastByteRangeEnd = resolvedOffset + range.length
                }
            } else if line.hasPrefix("#EXT-X-DISCONTINUITY") && !line.hasPrefix("#EXT-X-DISCONTINUITY-SEQUENCE") {
                pendingDiscontinuity = true
            } else if line.hasPrefix("#EXTINF:") {
                let raw = String(line.dropFirst("#EXTINF:".count))
                let durationPart = raw.split(separator: ",", maxSplits: 1).first.map(String.init) ?? "0"
                pendingDuration = Double(durationPart.trimmingCharacters(in: .whitespaces)) ?? 0
            } else if line.hasPrefix("#") {
                continue
            } else {
                guard let segmentURL = resolveURL(line, baseURL: baseURL) else {
                    throw DownloadError.invalidPlaylist("无效分片地址：\(line)")
                }
                let segment = HLSSegment(
                    uri: segmentURL,
                    sequenceNumber: sequenceNumber,
                    duration: pendingDuration ?? 0,
                    key: currentKey,
                    byteRange: pendingByteRange,
                    hasDiscontinuity: pendingDiscontinuity,
                    initMap: currentInitMap
                )
                segments.append(segment)
                sequenceNumber += 1
                pendingDuration = nil
                pendingByteRange = nil
                pendingDiscontinuity = false
            }
        }

        guard !segments.isEmpty else {
            throw DownloadError.invalidPlaylist("播放列表未包含任何视频分片")
        }
        return .media(segments: segments, initMap: firstInitMap)
    }

    // MARK: - Helpers

    static func resolveURL(_ raw: String, baseURL: URL) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("//") {
            let scheme = baseURL.scheme ?? "https"
            return resolveURL("\(scheme):\(trimmed)", baseURL: baseURL)
        }
        if let direct = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL, direct.scheme != nil {
            return direct
        }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.insert(charactersIn: "#%[]")
        guard let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: allowed),
              let resolved = URL(string: encoded, relativeTo: baseURL)?.absoluteURL,
              resolved.scheme != nil else {
            return nil
        }
        return resolved
    }

    static func parseAttributeList(_ raw: String) -> [String: String] {
        var result: [String: String] = [:]
        var index = raw.startIndex

        while index < raw.endIndex {
            while index < raw.endIndex && (raw[index] == "," || raw[index].isWhitespace) {
                index = raw.index(after: index)
            }
            guard index < raw.endIndex else { break }

            let keyStart = index
            while index < raw.endIndex && raw[index] != "=" && raw[index] != "," {
                index = raw.index(after: index)
            }
            let key = raw[keyStart..<index].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard index < raw.endIndex && raw[index] == "=" else {
                while index < raw.endIndex && raw[index] != "," {
                    index = raw.index(after: index)
                }
                continue
            }
            index = raw.index(after: index)

            let value: String
            if index < raw.endIndex && raw[index] == "\"" {
                index = raw.index(after: index)
                let valStart = index
                while index < raw.endIndex && raw[index] != "\"" {
                    index = raw.index(after: index)
                }
                value = String(raw[valStart..<index])
                if index < raw.endIndex {
                    index = raw.index(after: index)
                }
            } else {
                let valStart = index
                while index < raw.endIndex && raw[index] != "," {
                    index = raw.index(after: index)
                }
                value = raw[valStart..<index].trimmingCharacters(in: .whitespacesAndNewlines)
            }

            if !key.isEmpty {
                result[key] = value
            }
        }
        return result
    }

    private static func parseByteRange(_ raw: String) -> HLSByteRange? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "@", maxSplits: 1)
        guard let length = parts.first.flatMap({ Int64($0) }), length > 0 else {
            return nil
        }
        let offset = parts.count > 1 ? Int64(parts[1]) : nil
        return HLSByteRange(length: length, offset: offset)
    }

    private static func parseHexIV(_ raw: String) -> Data? {
        var hex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.lowercased().hasPrefix("0x") {
            hex.removeFirst(2)
        }
        guard !hex.isEmpty, hex.count <= 32 else { return nil }
        if hex.count < 32 {
            hex = String(repeating: "0", count: 32 - hex.count) + hex
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(16)
        var idx = hex.startIndex
        for _ in 0..<16 {
            let next = hex.index(idx, offsetBy: 2)
            guard let byte = UInt8(hex[idx..<next], radix: 16) else { return nil }
            bytes.append(byte)
            idx = next
        }
        return Data(bytes)
    }
}
