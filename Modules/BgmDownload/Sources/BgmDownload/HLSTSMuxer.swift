// BgmDownload
// Lossless HLS segment remuxer (fMP4 passthrough and MPEG-TS -> MP4 via AVAssetWriter).

import AVFoundation
import CoreMedia
import Foundation

struct HLSMuxSegmentInput: Sendable {
    let fileURL: URL
    let hasDiscontinuity: Bool
}

enum HLSMuxResult: Sendable {
    case mp4(URL)
    case tsFallback(URL)
}

enum HLSTSMuxer {
    private static let tsPacketSize = 188
    private static let probePacketCount = 5
    private static let maxFakeHeaderScanBytes = 65_536

    static func remux(
        initSegmentURL: URL?,
        segments: [HLSMuxSegmentInput],
        outputDirectory: URL,
        baseName: String,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> HLSMuxResult {
        try Task.checkCancellation()
        guard !segments.isEmpty else {
            throw DownloadError.muxingFailed("没有可封装的视频分片")
        }

        let mp4URL = outputDirectory.appendingPathComponent("\(baseName).mp4", isDirectory: false)
        let tsURL = outputDirectory.appendingPathComponent("\(baseName).ts", isDirectory: false)
        let fm = FileManager.default
        try? fm.removeItem(at: mp4URL)
        try? fm.removeItem(at: tsURL)

        let isFMP4: Bool
        if initSegmentURL != nil {
            isFMP4 = true
        } else if let probe = try? readLeadingBytes(from: segments[0].fileURL, count: 64) {
            isFMP4 = looksLikeFMP4(probe)
        } else {
            isFMP4 = false
        }

        if isFMP4 {
            try await remuxFMP4(
                initSegmentURL: initSegmentURL,
                segments: segments,
                outputURL: mp4URL,
                tempDirectory: outputDirectory,
                onProgress: onProgress
            )
            return .mp4(mp4URL)
        }

        do {
            try await remuxMPEGTS(
                segments: segments,
                outputURL: mp4URL,
                onProgress: onProgress
            )
            return .mp4(mp4URL)
        } catch is CancellationError {
            try? fm.removeItem(at: mp4URL)
            throw CancellationError()
        } catch {
            try? fm.removeItem(at: mp4URL)
            BgmDownload.logger.w("MPEG-TS to MP4 remux failed, falling back to stripped TS: \(error.localizedDescription)")
        }

        // Resilient fallback: concatenate stripped TS packets so offline playback / Files / Share still work.
        try concatenateStrippedTS(segments: segments, outputURL: tsURL, onProgress: onProgress)
        return .tsFallback(tsURL)
    }

    // MARK: - fMP4

    private static func looksLikeFMP4(_ data: Data) -> Bool {
        guard data.count >= 8 else { return false }
        let boxType = String(bytes: data[4..<8], encoding: .ascii) ?? ""
        return boxType == "ftyp" || boxType == "styp" || boxType == "moof"
    }

    private static func remuxFMP4(
        initSegmentURL: URL?,
        segments: [HLSMuxSegmentInput],
        outputURL: URL,
        tempDirectory: URL,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws {
        let assembledURL = tempDirectory.appendingPathComponent("assembled-\(UUID().uuidString).mp4", isDirectory: false)
        let fm = FileManager.default
        try? fm.removeItem(at: assembledURL)
        defer { try? fm.removeItem(at: assembledURL) }

        guard fm.createFile(atPath: assembledURL.path, contents: nil) else {
            throw DownloadError.muxingFailed("无法创建临时合并文件")
        }
        let writer = try FileHandle(forWritingTo: assembledURL)
        defer { try? writer.close() }

        if let initSegmentURL {
            try appendFile(at: initSegmentURL, to: writer)
        }
        for (index, segment) in segments.enumerated() {
            try Task.checkCancellation()
            try appendFile(at: segment.fileURL, to: writer)
            onProgress?(Double(index + 1) / Double(segments.count) * 0.6)
        }
        try writer.close()

        let asset = AVURLAsset(url: assembledURL)
        guard let exportSession = AVAssetExportSession(
            asset: asset,
            presetName: AVAssetExportPresetPassthrough
        ) else {
            try moveReplacing(from: assembledURL, to: outputURL)
            onProgress?(1.0)
            return
        }

        exportSession.outputURL = outputURL
        exportSession.outputFileType = .mp4
        exportSession.shouldOptimizeForNetworkUse = true

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            exportSession.exportAsynchronously {
                continuation.resume()
            }
        }
        try Task.checkCancellation()

        if exportSession.status == .completed, fm.fileExists(atPath: outputURL.path) {
            onProgress?(1.0)
            return
        }

        BgmDownload.logger.w(
            "fMP4 passthrough export failed (status=\(exportSession.status.rawValue), error=\(exportSession.error?.localizedDescription ?? "none")); using assembled MP4"
        )
        try? fm.removeItem(at: outputURL)
        try moveReplacing(from: assembledURL, to: outputURL)
        onProgress?(1.0)
    }

    // MARK: - Stripped TS Fallback

    private static func concatenateStrippedTS(
        segments: [HLSMuxSegmentInput],
        outputURL: URL,
        onProgress: (@Sendable (Double) -> Void)?
    ) throws {
        let fm = FileManager.default
        guard fm.createFile(atPath: outputURL.path, contents: nil) else {
            throw DownloadError.muxingFailed("无法创建输出文件")
        }
        let writer = try FileHandle(forWritingTo: outputURL)
        defer { try? writer.close() }

        for (index, segment) in segments.enumerated() {
            try Task.checkCancellation()
            let raw = try Data(contentsOf: segment.fileURL, options: .mappedIfSafe)
            guard let syncOffset = findTSSyncOffset(in: raw) else {
                writer.write(raw)
                continue
            }
            let aligned = raw.subdata(in: syncOffset..<raw.count)
            writer.write(aligned)
            onProgress?(Double(index + 1) / Double(segments.count))
        }
        try writer.close()
    }

    // MARK: - Fake-Header Stripping

    static func findTSSyncOffset(in data: Data, packetStride: Int = tsPacketSize) -> Int? {
        guard packetStride >= tsPacketSize, data.count > packetStride else { return nil }
        let limit = min(maxFakeHeaderScanBytes, data.count - tsPacketSize)
        let required = min(3, (data.count - 1) / packetStride + 1)
        return data.withUnsafeBytes { rawBuffer -> Int? in
            guard let ptr = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return nil }
            for offset in 0...limit where ptr[offset] == 0x47 {
                guard offset + (required - 1) * packetStride < data.count else { break }
                let available = (data.count - offset - 1) / packetStride + 1
                let checks = min(probePacketCount, available)
                if (1..<checks).allSatisfy({ ptr[offset + $0 * packetStride] == 0x47 }) {
                    return offset
                }
            }
            return nil
        }
    }

    // MARK: - MPEG-TS -> MP4

    struct TransportStream {
        let url: URL
        let syncOffset: Int
        let packetStride: Int
    }

    static func probeTransportStream(at url: URL) throws -> TransportStream? {
        // M2TS adds a four-byte timestamp before each 188-byte TS packet.
        let strides = [tsPacketSize, tsPacketSize + 4]
        let header = try readLeadingBytes(from: url, count: maxFakeHeaderScanBytes + probePacketCount * (tsPacketSize + 4))
        guard !looksLikeFMP4(header) else { return nil }
        for stride in strides {
            if let offset = findTSSyncOffset(in: header, packetStride: stride) {
                return TransportStream(url: url, syncOffset: offset, packetStride: stride)
            }
        }
        return nil
    }

    /// A completed download can be an entire episode. Keep packet boundaries aligned
    /// and preserve the demuxer's pending PES data between reads.
    static func remuxTransportStream(
        _ stream: TransportStream,
        to outputURL: URL,
        onProgress: (Int) async -> Void
    ) async throws {
        let reader = try FileHandle(forReadingFrom: stream.url)
        defer { try? reader.close() }
        let size = try reader.seekToEnd()
        var position = UInt64(stream.syncOffset)
        try reader.seek(toOffset: position)

        let demuxer = TSDemuxer(packetStride: stream.packetStride)
        let writer = try TSMP4Writer(outputURL: outputURL)
        defer { writer.cancelIfNeeded() }
        var lastPercent = 0
        while position < size {
            try Task.checkCancellation()
            let length = min(stream.packetStride * 8192, Int(size - position))
            guard let chunk = try reader.read(upToCount: length), chunk.count == length else {
                throw DownloadError.muxingFailed("读取视频文件失败")
            }
            let packets = demuxer.demux(segmentData: chunk, aligned: true)
            guard !demuxer.hasUnsupportedAudio else {
                throw DownloadError.muxingFailed("此视频的音轨需要转码")
            }
            try writer.append(packets, expectsAudio: demuxer.hasAAC)
            position += UInt64(chunk.count)
            let percent = min(99, Int(position * 100 / size))
            if percent > lastPercent {
                await onProgress(percent)
                lastPercent = percent
            }
        }
        try writer.append(demuxer.flush(), expectsAudio: demuxer.hasAAC)
        try await writer.finish()
        await onProgress(100)
    }

    private static func remuxMPEGTS(
        segments: [HLSMuxSegmentInput],
        outputURL: URL,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws {
        let demuxer = TSDemuxer()
        let writer = try TSMP4Writer(outputURL: outputURL)
        defer { writer.cancelIfNeeded() }
        for (index, segment) in segments.enumerated() {
            try Task.checkCancellation()
            if segment.hasDiscontinuity {
                demuxer.handleDiscontinuity()
            }
            let data = try Data(contentsOf: segment.fileURL, options: .mappedIfSafe)
            let packets = demuxer.demux(segmentData: data)
            try writer.append(packets, expectsAudio: demuxer.hasAAC)
            onProgress?(Double(index + 1) / Double(segments.count) * 0.92)
        }
        try writer.append(demuxer.flush(), expectsAudio: demuxer.hasAAC)
        try await writer.finish()
        onProgress?(1.0)
    }

    // MARK: - File Helpers

    private static func readLeadingBytes(from url: URL, count: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: count) ?? Data()
    }

    private static func appendFile(at url: URL, to writer: FileHandle) throws {
        let reader = try FileHandle(forReadingFrom: url)
        defer { try? reader.close() }
        let chunkSize = 1_048_576
        while true {
            guard let chunk = try reader.read(upToCount: chunkSize), !chunk.isEmpty else {
                break
            }
            writer.write(chunk)
        }
    }

    private static func moveReplacing(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.moveItem(at: source, to: destination)
    }
}

// MARK: - TS Demuxer

private enum TSVideoCodec: Equatable {
    case h264
    case hevc
}

private enum TSPESKind: Equatable {
    case video(codec: TSVideoCodec, isKeyframeCandidate: Bool)
    case audioAAC
}

private struct TSPESPacket {
    let kind: TSPESKind
    let pts: Int64
    let dts: Int64
    let payload: Data
}

private final class TSDemuxer {
    private static let packetSize = 188
    private static let maxPTS33: Int64 = 1 << 33
    private static let halfPTS33: Int64 = 1 << 32

    private let packetStride: Int
    private var pmtPID: UInt16?
    private var videoPID: UInt16?
    private var videoCodec: TSVideoCodec?
    private var audioPID: UInt16?
    private var hasOtherAudio = false

    var hasAAC: Bool { audioPID != nil }
    var hasUnsupportedAudio: Bool { hasOtherAudio && !hasAAC }

    private var pesBuffers: [UInt16: Data] = [:]
    private var pesIsVideo: [UInt16: Bool] = [:]

    private var ptsOffset: Int64 = 0
    private var lastRawPTS: Int64?
    private var maxNormalizedPTS: Int64 = 0
    private var pendingDiscontinuityAdjustment = false

    init(packetStride: Int = packetSize) {
        self.packetStride = packetStride
    }

    func handleDiscontinuity() {
        pendingDiscontinuityAdjustment = true
    }

    func demux(segmentData: Data, aligned: Bool = false) -> [TSPESPacket] {
        guard let syncOffset = aligned ? 0 : HLSTSMuxer.findTSSyncOffset(in: segmentData) else {
            return []
        }

        var emitted: [TSPESPacket] = []
        segmentData.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
            let count = segmentData.count
            var offset = syncOffset

            while offset + Self.packetSize <= count {
                if base[offset] != 0x47 {
                    // Resynchronize on next 0x47 byte if padding appears between packets.
                    if let next = findNextSync(base: base, from: offset + 1, limit: count) {
                        offset = next
                        continue
                    }
                    break
                }

                let b1 = base[offset + 1]
                let b2 = base[offset + 2]
                let b3 = base[offset + 3]

                let payloadUnitStart = (b1 & 0x40) != 0
                let pid = (UInt16(b1 & 0x1F) << 8) | UInt16(b2)
                let adaptationControl = (b3 >> 4) & 0x03

                var payloadStart = offset + 4
                let packetEnd = offset + Self.packetSize

                if adaptationControl == 2 || adaptationControl == 0 {
                    offset += packetStride
                    continue
                }
                if adaptationControl == 3 {
                    guard payloadStart < packetEnd else {
                        offset += packetStride
                        continue
                    }
                    let adaptationLength = Int(base[payloadStart])
                    payloadStart += 1 + adaptationLength
                    if payloadStart >= packetEnd {
                        offset += packetStride
                        continue
                    }
                }

                let payloadLength = packetEnd - payloadStart
                if pid == 0x0000 {
                    parsePAT(ptr: base + payloadStart, length: payloadLength, payloadUnitStart: payloadUnitStart)
                } else if let pmtPID, pid == pmtPID {
                    parsePMT(ptr: base + payloadStart, length: payloadLength, payloadUnitStart: payloadUnitStart)
                } else if pid == videoPID || pid == audioPID {
                    let isVideo = (pid == videoPID)
                    if payloadUnitStart {
                        if let existing = pesBuffers.removeValue(forKey: pid), !existing.isEmpty {
                            if let pkt = parsePES(data: existing, isVideo: isVideo) {
                                emitted.append(pkt)
                            }
                        }
                        pesBuffers[pid] = Data(bytes: base + payloadStart, count: payloadLength)
                        pesIsVideo[pid] = isVideo
                    } else {
                        pesBuffers[pid]?.append(base + payloadStart, count: payloadLength)
                    }
                }

                offset += packetStride
            }
        }
        return emitted
    }

    func flush() -> [TSPESPacket] {
        var emitted: [TSPESPacket] = []
        let pids = pesBuffers.keys.sorted()
        for pid in pids {
            guard let buffer = pesBuffers.removeValue(forKey: pid),
                  let isVideo = pesIsVideo.removeValue(forKey: pid) else { continue }
            if let pkt = parsePES(data: buffer, isVideo: isVideo) {
                emitted.append(pkt)
            }
        }
        return emitted
    }

    private func findNextSync(base: UnsafePointer<UInt8>, from start: Int, limit: Int) -> Int? {
        var idx = start
        while idx + Self.packetSize <= limit {
            if base[idx] == 0x47 {
                if idx + packetStride >= limit || base[idx + packetStride] == 0x47 {
                    return idx
                }
            }
            idx += 1
        }
        return nil
    }

    private func parsePAT(ptr: UnsafePointer<UInt8>, length: Int, payloadUnitStart: Bool) {
        var idx = 0
        if payloadUnitStart {
            guard length > 0 else { return }
            idx = 1 + Int(ptr[0])
        }
        guard idx + 8 <= length, ptr[idx] == 0x00 else { return }
        let sectionLength = Int(ptr[idx + 1] & 0x0F) << 8 | Int(ptr[idx + 2])
        let end = min(length, idx + 3 + sectionLength - 4)
        var pos = idx + 8
        while pos + 4 <= end {
            let programNumber = (UInt16(ptr[pos]) << 8) | UInt16(ptr[pos + 1])
            let programPID = (UInt16(ptr[pos + 2] & 0x1F) << 8) | UInt16(ptr[pos + 3])
            if programNumber != 0 {
                pmtPID = programPID
                return
            }
            pos += 4
        }
    }

    private func parsePMT(ptr: UnsafePointer<UInt8>, length: Int, payloadUnitStart: Bool) {
        var idx = 0
        if payloadUnitStart {
            guard length > 0 else { return }
            idx = 1 + Int(ptr[0])
        }
        guard idx + 12 <= length, ptr[idx] == 0x02 else { return }
        let sectionLength = Int(ptr[idx + 1] & 0x0F) << 8 | Int(ptr[idx + 2])
        let programInfoLength = Int(ptr[idx + 10] & 0x0F) << 8 | Int(ptr[idx + 11])
        let end = min(length, idx + 3 + sectionLength - 4)
        var pos = idx + 12 + programInfoLength
        while pos + 5 <= end {
            let streamType = ptr[pos]
            let elementaryPID = (UInt16(ptr[pos + 1] & 0x1F) << 8) | UInt16(ptr[pos + 2])
            let esInfoLength = Int(ptr[pos + 3] & 0x0F) << 8 | Int(ptr[pos + 4])
            switch streamType {
            case 0x1B: // H.264
                if videoPID == nil {
                    videoPID = elementaryPID
                    videoCodec = .h264
                }
            case 0x24: // HEVC
                if videoPID == nil {
                    videoPID = elementaryPID
                    videoCodec = .hevc
                }
            case 0x03, 0x04, 0x11, 0x81, 0x87: // MPEG audio, LATM, AC-3, E-AC-3
                hasOtherAudio = true
            case 0x0F: // AAC ADTS
                if audioPID == nil {
                    audioPID = elementaryPID
                }
            default:
                break
            }
            pos += 5 + esInfoLength
        }
    }

    private func parsePES(data: Data, isVideo: Bool) -> TSPESPacket? {
        guard data.count >= 9 else { return nil }
        let bytes = [UInt8](data)
        guard bytes[0] == 0x00, bytes[1] == 0x00, bytes[2] == 0x01 else { return nil }
        let flags = bytes[7]
        let headerLength = Int(bytes[8])
        let payloadOffset = 9 + headerLength
        guard payloadOffset < bytes.count else { return nil }

        let ptsDtsFlags = (flags >> 6) & 0x03
        var rawPTS: Int64?
        var rawDTS: Int64?

        if ptsDtsFlags >= 2 && bytes.count >= 14 {
            rawPTS = readTimestamp(bytes, offset: 9)
            if ptsDtsFlags == 3 && bytes.count >= 19 {
                rawDTS = readTimestamp(bytes, offset: 14)
            }
        }
        guard let extractedPTS = rawPTS else { return nil }
        let extractedDTS = rawDTS ?? extractedPTS

        let normalizedPTS = normalizeTimestamp(extractedPTS)
        let dtsDelta = extractedDTS - extractedPTS
        let normalizedDTS = normalizedPTS + dtsDelta
        let payload = data.subdata(in: payloadOffset..<data.count)

        if isVideo {
            guard let codec = videoCodec else { return nil }
            let isKeyframe = (bytes[6] & 0x04) != 0
            return TSPESPacket(
                kind: .video(codec: codec, isKeyframeCandidate: isKeyframe),
                pts: normalizedPTS,
                dts: normalizedDTS,
                payload: payload
            )
        } else {
            return TSPESPacket(
                kind: .audioAAC,
                pts: normalizedPTS,
                dts: normalizedDTS,
                payload: payload
            )
        }
    }

    private func readTimestamp(_ bytes: [UInt8], offset: Int) -> Int64 {
        let p0 = Int64(bytes[offset] & 0x0E) << 29
        let p1 = Int64(bytes[offset + 1]) << 22
        let p2 = Int64(bytes[offset + 2] & 0xFE) << 14
        let p3 = Int64(bytes[offset + 3]) << 7
        let p4 = Int64(bytes[offset + 4] & 0xFE) >> 1
        return p0 | p1 | p2 | p3 | p4
    }

    private func normalizeTimestamp(_ rawPTS: Int64) -> Int64 {
        if pendingDiscontinuityAdjustment {
            pendingDiscontinuityAdjustment = false
            // Place the new timeline immediately after the previous timeline's max timestamp.
            ptsOffset = (maxNormalizedPTS + 3000) - rawPTS
            lastRawPTS = rawPTS
        } else if let prev = lastRawPTS {
            if rawPTS + Self.halfPTS33 < prev {
                // 33-bit clock wrap-around.
                ptsOffset += Self.maxPTS33
            } else if prev + Self.halfPTS33 < rawPTS {
                ptsOffset -= Self.maxPTS33
            }
            lastRawPTS = rawPTS
        } else {
            lastRawPTS = rawPTS
        }
        let normalized = rawPTS + ptsOffset
        if normalized > maxNormalizedPTS {
            maxNormalizedPTS = normalized
        }
        return normalized
    }
}

// MARK: - AVAssetWriter MP4 Remuxer

private struct QueuedVideoFrame {
    let nals: [Data]
    let pts: CMTime
    let dts: CMTime
    let isSync: Bool
    let codec: TSVideoCodec
}

private struct QueuedAudioFrame {
    let rawAAC: Data
    let pts: CMTime
    let sampleRate: Double
}

private final class TSMP4Writer {
    private static let aacSampleRates: [Double] = [
        96000, 88200, 64000, 48000, 44100, 32000,
        24000, 22050, 16000, 12000, 11025, 8000, 7350,
    ]

    private let assetWriter: AVAssetWriter
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var videoFormatDesc: CMVideoFormatDescription?
    private var audioFormatDesc: CMAudioFormatDescription?
    private var audioConfigBytes: [UInt8]?

    private var h264SPS: Data?
    private var h264PPS: Data?
    private var hevcVPS: Data?
    private var hevcSPS: Data?
    private var hevcPPS: Data?

    private var pendingVideoFrames: [QueuedVideoFrame] = []
    private var pendingAudioFrames: [QueuedAudioFrame] = []
    private var expectsAudio = false
    private var hasStartedSession = false

    init(outputURL: URL) throws {
        assetWriter = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        assetWriter.shouldOptimizeForNetworkUse = true
    }

    func append(_ packets: [TSPESPacket], expectsAudio: Bool) throws {
        self.expectsAudio = expectsAudio
        for packet in packets {
            try Task.checkCancellation()
            switch packet.kind {
            case .video(let codec, let isKeyframeCandidate):
                try appendVideoPES(
                    payload: packet.payload,
                    pts90k: packet.pts,
                    dts90k: packet.dts,
                    codec: codec,
                    isKeyframeCandidate: isKeyframeCandidate
                )
            case .audioAAC:
                try appendAudioADTS(payload: packet.payload, pts90k: packet.pts)
            }
        }
    }

    private func appendVideoPES(
        payload: Data,
        pts90k: Int64,
        dts90k: Int64,
        codec: TSVideoCodec,
        isKeyframeCandidate: Bool
    ) throws {
        let nals = splitAnnexBNALs(payload)
        guard !nals.isEmpty else { return }

        var frameNALs: [Data] = []
        var isSync = isKeyframeCandidate
        var paramSetsChanged = false

        for nal in nals {
            guard !nal.isEmpty else { continue }
            switch codec {
            case .h264:
                let nalType = nal[0] & 0x1F
                switch nalType {
                case 7: // SPS
                    if h264SPS != nal { h264SPS = nal; paramSetsChanged = true }
                case 8: // PPS
                    if h264PPS != nal { h264PPS = nal; paramSetsChanged = true }
                case 9: // AUD
                    continue
                case 5: // IDR slice
                    isSync = true
                    frameNALs.append(nal)
                default:
                    frameNALs.append(nal)
                }
            case .hevc:
                let nalType = (nal[0] >> 1) & 0x3F
                switch nalType {
                case 32: // VPS
                    if hevcVPS != nal { hevcVPS = nal; paramSetsChanged = true }
                case 33: // SPS
                    if hevcSPS != nal { hevcSPS = nal; paramSetsChanged = true }
                case 34: // PPS
                    if hevcPPS != nal { hevcPPS = nal; paramSetsChanged = true }
                case 35: // AUD
                    continue
                case 19, 20, 21: // IDR / CRA
                    isSync = true
                    frameNALs.append(nal)
                default:
                    frameNALs.append(nal)
                }
            }
        }

        if videoFormatDesc == nil || paramSetsChanged {
            if let desc = makeVideoFormatDescription(codec: codec) {
                videoFormatDesc = desc
                if videoInput == nil {
                    let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: desc)
                    input.expectsMediaDataInRealTime = false
                    if assetWriter.canAdd(input) {
                        assetWriter.add(input)
                        videoInput = input
                    }
                }
            }
        }

        guard !frameNALs.isEmpty else { return }

        let pts = CMTime(value: pts90k, timescale: 90_000)
        let dts = CMTime(value: dts90k, timescale: 90_000)
        pendingVideoFrames.append(
            QueuedVideoFrame(nals: frameNALs, pts: pts, dts: dts, isSync: isSync, codec: codec)
        )
        try flushIfReady()
    }

    private func appendAudioADTS(payload: Data, pts90k: Int64) throws {
        let bytes = [UInt8](payload)
        var offset = 0
        var frameIndex = 0
        let basePTS = Double(pts90k) / 90_000.0

        while offset + 7 <= bytes.count {
            // Find ADTS syncword 0xFFF.
            if bytes[offset] != 0xFF || (bytes[offset + 1] & 0xF0) != 0xF0 {
                offset += 1
                continue
            }
            let protectionAbsent = (bytes[offset + 1] & 0x01) != 0
            let headerSize = protectionAbsent ? 7 : 9
            guard offset + headerSize <= bytes.count else { break }

            let profile = (bytes[offset + 2] >> 6) & 0x03
            let freqIndex = Int((bytes[offset + 2] >> 2) & 0x0F)
            let channelConfig = ((bytes[offset + 2] & 0x01) << 2) | ((bytes[offset + 3] >> 6) & 0x03)
            let frameLength = (Int(bytes[offset + 3] & 0x03) << 11)
                | (Int(bytes[offset + 4]) << 3)
                | (Int(bytes[offset + 5] >> 5) & 0x07)

            guard frameLength > headerSize,
                  offset + frameLength <= bytes.count,
                  freqIndex < Self.aacSampleRates.count else {
                break
            }

            let sampleRate = Self.aacSampleRates[freqIndex]
            let audioObjectType = profile + 1
            let asc0 = (audioObjectType << 3) | (UInt8(freqIndex) >> 1)
            let asc1 = ((UInt8(freqIndex) & 0x01) << 7) | (channelConfig << 3)
            let ascBytes: [UInt8] = [asc0, asc1]

            if audioFormatDesc == nil {
                guard !hasStartedSession else {
                    throw DownloadError.muxingFailed("音轨初始化过晚")
                }
                if let desc = makeAACFormatDescription(
                    audioSpecificConfig: ascBytes,
                    sampleRate: sampleRate,
                    channelCount: UInt32(max(1, channelConfig))
                ) {
                    audioFormatDesc = desc
                    audioConfigBytes = ascBytes
                    let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: desc)
                    input.expectsMediaDataInRealTime = false
                    if assetWriter.canAdd(input) {
                        assetWriter.add(input)
                        audioInput = input
                    }
                }
            }

            let rawAAC = Data(bytes[(offset + headerSize)..<(offset + frameLength)])
            let framePTSSeconds = basePTS + (Double(frameIndex) * 1024.0 / sampleRate)
            let pts = CMTime(seconds: framePTSSeconds, preferredTimescale: 90_000)
            pendingAudioFrames.append(QueuedAudioFrame(rawAAC: rawAAC, pts: pts, sampleRate: sampleRate))

            offset += frameLength
            frameIndex += 1
        }

        try flushIfReady()
    }

    func finish() async throws {
        try Task.checkCancellation()
        guard videoInput != nil, hasStartedSession || !pendingVideoFrames.isEmpty else {
            throw DownloadError.muxingFailed("未找到可封装的视频轨道")
        }
        guard !expectsAudio || audioInput != nil else {
            throw DownloadError.muxingFailed("未找到可封装的音频轨道")
        }
        try flushIfReady()
        // Finish each input as soon as it drains. The writer may hold one track
        // back until the other has supplied its last sample.
        var videoFinished = false
        var audioFinished = audioInput == nil
        while true {
            if !videoFinished && pendingVideoFrames.isEmpty {
                videoInput?.markAsFinished()
                videoFinished = true
            }
            if !audioFinished && pendingAudioFrames.isEmpty {
                audioInput?.markAsFinished()
                audioFinished = true
            }
            if videoFinished && audioFinished { break }
            try await Task.sleep(nanoseconds: 5_000_000)
            try drainReadyFrames()
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            assetWriter.finishWriting {
                continuation.resume()
            }
        }
        if assetWriter.status != .completed {
            throw DownloadError.muxingFailed(
                assetWriter.error?.localizedDescription ?? "MP4 封装未正常完成"
            )
        }
    }

    func cancelIfNeeded() {
        if assetWriter.status == .writing {
            assetWriter.cancelWriting()
        }
    }

    // MARK: - Session & Flushing

    private func flushIfReady() throws {
        // All advertised tracks must be added before AVAssetWriter starts.
        if !hasStartedSession, videoInput != nil, !expectsAudio || audioInput != nil,
           let videoStart = pendingVideoFrames.lazy.map(\.pts).min() {
            let start = min(videoStart, pendingAudioFrames.lazy.map(\.pts).min() ?? videoStart)
            guard assetWriter.startWriting() else {
                throw DownloadError.muxingFailed(assetWriter.error?.localizedDescription ?? "无法启动 MP4 写入器")
            }
            assetWriter.startSession(atSourceTime: start)
            hasStartedSession = true
        }
        if hasStartedSession {
            try drainReadyFrames()
        }
        // A missing track or an invalid format must not buffer a whole episode.
        guard pendingVideoFrames.count <= 300, pendingAudioFrames.count <= 512 else {
            throw DownloadError.muxingFailed("音视频轨道无法同步写入")
        }
    }

    private func drainReadyFrames() throws {
        guard assetWriter.status == .writing else {
            throw DownloadError.muxingFailed(assetWriter.error?.localizedDescription ?? "MP4 写入中断")
        }
        if let videoInput {
            while !pendingVideoFrames.isEmpty && videoInput.isReadyForMoreMediaData {
                try Task.checkCancellation()
                guard let sample = makeVideoSampleBuffer(for: pendingVideoFrames.removeFirst()),
                      videoInput.append(sample) else {
                    throw DownloadError.muxingFailed(assetWriter.error?.localizedDescription ?? "视频帧写入失败")
                }
            }
        }
        if let audioInput {
            while !pendingAudioFrames.isEmpty && audioInput.isReadyForMoreMediaData {
                try Task.checkCancellation()
                guard let sample = makeAudioSampleBuffer(for: pendingAudioFrames.removeFirst()),
                      audioInput.append(sample) else {
                    throw DownloadError.muxingFailed(assetWriter.error?.localizedDescription ?? "音频帧写入失败")
                }
            }
        }
    }

    // MARK: - Format Descriptions & Sample Buffers

    private func makeVideoFormatDescription(codec: TSVideoCodec) -> CMVideoFormatDescription? {
        switch codec {
        case .h264:
            guard let sps = h264SPS, let pps = h264PPS else { return nil }
            var formatDesc: CMVideoFormatDescription?
            let status: OSStatus = sps.withUnsafeBytes { spsRaw in
                pps.withUnsafeBytes { ppsRaw in
                    guard let spsBase = spsRaw.bindMemory(to: UInt8.self).baseAddress,
                          let ppsBase = ppsRaw.bindMemory(to: UInt8.self).baseAddress else {
                        return -1
                    }
                    let pointers: [UnsafePointer<UInt8>] = [spsBase, ppsBase]
                    let sizes: [Int] = [sps.count, pps.count]
                    return pointers.withUnsafeBufferPointer { ptrBuf in
                        sizes.withUnsafeBufferPointer { sizeBuf in
                            CMVideoFormatDescriptionCreateFromH264ParameterSets(
                                allocator: kCFAllocatorDefault,
                                parameterSetCount: 2,
                                parameterSetPointers: ptrBuf.baseAddress!,
                                parameterSetSizes: sizeBuf.baseAddress!,
                                nalUnitHeaderLength: 4,
                                formatDescriptionOut: &formatDesc
                            )
                        }
                    }
                }
            }
            return status == noErr ? formatDesc : nil

        case .hevc:
            guard let vps = hevcVPS, let sps = hevcSPS, let pps = hevcPPS else { return nil }
            var formatDesc: CMVideoFormatDescription?
            let status: OSStatus = vps.withUnsafeBytes { vpsRaw in
                sps.withUnsafeBytes { spsRaw in
                    pps.withUnsafeBytes { ppsRaw in
                        guard let vpsBase = vpsRaw.bindMemory(to: UInt8.self).baseAddress,
                              let spsBase = spsRaw.bindMemory(to: UInt8.self).baseAddress,
                              let ppsBase = ppsRaw.bindMemory(to: UInt8.self).baseAddress else {
                            return -1
                        }
                        let pointers: [UnsafePointer<UInt8>] = [vpsBase, spsBase, ppsBase]
                        let sizes: [Int] = [vps.count, sps.count, pps.count]
                        return pointers.withUnsafeBufferPointer { ptrBuf in
                            sizes.withUnsafeBufferPointer { sizeBuf in
                                CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                                    allocator: kCFAllocatorDefault,
                                    parameterSetCount: 3,
                                    parameterSetPointers: ptrBuf.baseAddress!,
                                    parameterSetSizes: sizeBuf.baseAddress!,
                                    nalUnitHeaderLength: 4,
                                    extensions: nil,
                                    formatDescriptionOut: &formatDesc
                                )
                            }
                        }
                    }
                }
            }
            return status == noErr ? formatDesc : nil
        }
    }

    private func makeAACFormatDescription(
        audioSpecificConfig: [UInt8],
        sampleRate: Double,
        channelCount: UInt32
    ) -> CMAudioFormatDescription? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 1024,
            mBytesPerFrame: 0,
            mChannelsPerFrame: channelCount,
            mBitsPerChannel: 0,
            mReserved: 0
        )
        let esds = buildESDS(audioSpecificConfig: audioSpecificConfig)
        var formatDesc: CMAudioFormatDescription?
        let status = esds.withUnsafeBytes { raw in
            CMAudioFormatDescriptionCreate(
                allocator: kCFAllocatorDefault,
                asbd: &asbd,
                layoutSize: 0,
                layout: nil,
                magicCookieSize: esds.count,
                magicCookie: raw.baseAddress,
                extensions: nil,
                formatDescriptionOut: &formatDesc
            )
        }
        return status == noErr ? formatDesc : nil
    }

    private func buildESDS(audioSpecificConfig asc: [UInt8]) -> Data {
        // Minimal MPEG-4 Audio esds atom payload wrapping AudioSpecificConfig.
        let ascLen = UInt8(asc.count)
        let decoderConfigLen = UInt8(13 + 2 + asc.count)
        let esDescriptorLen = UInt8(3 + 2 + decoderConfigLen + 3)

        var data = Data()
        data.append(contentsOf: [0x00, 0x00, 0x00, 0x00]) // version & flags
        data.append(contentsOf: [0x03, esDescriptorLen, 0x00, 0x01, 0x00]) // ES_Descriptor
        data.append(contentsOf: [0x04, decoderConfigLen, 0x40, 0x15, 0x00, 0x00, 0x00]) // DecoderConfigDescriptor
        data.append(contentsOf: [0x00, 0x00, 0x00, 0x00]) // maxBitrate
        data.append(contentsOf: [0x00, 0x00, 0x00, 0x00]) // avgBitrate
        data.append(contentsOf: [0x05, ascLen]) // DecoderSpecificInfo
        data.append(contentsOf: asc)
        data.append(contentsOf: [0x06, 0x01, 0x02]) // SLConfigDescriptor
        return data
    }

    private func makeVideoSampleBuffer(for frame: QueuedVideoFrame) -> CMSampleBuffer? {
        guard let formatDesc = videoFormatDesc else { return nil }
        var combined = Data()
        var totalSize = 0
        for nal in frame.nals {
            totalSize += 4 + nal.count
        }
        combined.reserveCapacity(totalSize)
        for nal in frame.nals {
            var length = UInt32(nal.count).bigEndian
            withUnsafeBytes(of: &length) { combined.append(contentsOf: $0) }
            combined.append(nal)
        }

        guard let blockBuffer = makeHeapBlockBuffer(copying: combined) else { return nil }

        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: frame.pts,
            decodeTimeStamp: frame.dts
        )
        var sampleSize = combined.count
        var sampleBuffer: CMSampleBuffer?
        let status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDesc,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard status == noErr, let sampleBuffer else { return nil }

        if !frame.isSync,
           let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true) {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        return sampleBuffer
    }

    private func makeAudioSampleBuffer(for frame: QueuedAudioFrame) -> CMSampleBuffer? {
        guard let formatDesc = audioFormatDesc else { return nil }
        guard let blockBuffer = makeHeapBlockBuffer(copying: frame.rawAAC) else { return nil }

        let duration = CMTime(value: 1024, timescale: CMTimeScale(frame.sampleRate))
        var timing = CMSampleTimingInfo(
            duration: duration,
            presentationTimeStamp: frame.pts,
            decodeTimeStamp: .invalid
        )
        var sampleSize = frame.rawAAC.count
        var sampleBuffer: CMSampleBuffer?
        let status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDesc,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        return status == noErr ? sampleBuffer : nil
    }

    private func makeHeapBlockBuffer(copying data: Data) -> CMBlockBuffer? {
        var blockBuffer: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: data.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: data.count,
            flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &blockBuffer
        )
        guard status == kCMBlockBufferNoErr, let blockBuffer else { return nil }
        status = data.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(
                with: ptr,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: data.count
            )
        }
        return status == kCMBlockBufferNoErr ? blockBuffer : nil
    }

    private func splitAnnexBNALs(_ data: Data) -> [Data] {
        let bytes = [UInt8](data)
        let count = bytes.count
        var nals: [Data] = []
        var nalStart: Int?
        var idx = 0

        while idx + 2 < count {
            if bytes[idx] == 0x00 && bytes[idx + 1] == 0x00 {
                let startCodeLength: Int
                if bytes[idx + 2] == 0x01 {
                    startCodeLength = 3
                } else if idx + 3 < count && bytes[idx + 2] == 0x00 && bytes[idx + 3] == 0x01 {
                    startCodeLength = 4
                } else {
                    idx += 1
                    continue
                }
                if let start = nalStart, start < idx {
                    nals.append(Data(bytes[start..<idx]))
                }
                idx += startCodeLength
                nalStart = idx
                continue
            }
            idx += 1
        }
        if let start = nalStart, start < count {
            nals.append(Data(bytes[start..<count]))
        }
        return nals
    }
}
