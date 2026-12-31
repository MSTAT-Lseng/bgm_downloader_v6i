import Foundation
import XCTest
@testable import BgmDownload

final class TransportStreamTests: XCTestCase {
    func testDetectsTransportStreamBehindPrefixDespiteMP4Extension() throws {
        let url = temporaryFile("mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let prefix = Data("prefix".utf8)
        try (prefix + nullPackets(count: 5)).write(to: url)

        let stream = try XCTUnwrap(HLSTSMuxer.probeTransportStream(at: url))
        XCTAssertEqual(stream.syncOffset, prefix.count)
        XCTAssertEqual(stream.packetStride, 188)
    }

    func testDetectsTimestampedM2TSPackets() throws {
        let url = temporaryFile("m2ts")
        defer { try? FileManager.default.removeItem(at: url) }
        try nullPackets(count: 5, timestampBytes: 4).write(to: url)

        let stream = try XCTUnwrap(HLSTSMuxer.probeTransportStream(at: url))
        XCTAssertEqual(stream.syncOffset, 4)
        XCTAssertEqual(stream.packetStride, 192)
    }

    func testMP4FileTypeBoxTakesPrecedenceOverEmbeddedSyncBytes() throws {
        let url = temporaryFile("mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let header = Data([0, 0, 0, 16]) + Data("ftypisom".utf8) + Data(repeating: 0, count: 4)
        try (header + nullPackets(count: 5)).write(to: url)

        XCTAssertNil(try HLSTSMuxer.probeTransportStream(at: url))
    }

    func testRemuxRejectsMissingVideoWithoutChangingTheDownload() async throws {
        let url = temporaryFile("ts")
        let output = temporaryFile("mp4")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: output)
        }
        let data = nullPackets(count: 10_000)
        try data.write(to: url)
        let stream = try XCTUnwrap(HLSTSMuxer.probeTransportStream(at: url))
        var progress: [Int] = []
        do {
            try await HLSTSMuxer.remuxTransportStream(stream, to: output) { progress.append($0) }
            XCTFail("A transport stream without a video track cannot become an MP4")
        } catch DownloadError.muxingFailed {
            XCTAssertFalse(progress.isEmpty)
            XCTAssertFalse(progress.contains(100))
            XCTAssertEqual(try Data(contentsOf: url), data)
        }
    }

    private func temporaryFile(_ ext: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
    }

    private func nullPackets(count: Int, timestampBytes: Int = 0) -> Data {
        var packet = Data(repeating: 0, count: timestampBytes)
        packet.append(contentsOf: [0x47, 0x1F, 0xFF, 0x10])
        packet.append(Data(repeating: 0xFF, count: 184))
        var data = Data()
        for _ in 0..<count { data.append(packet) }
        return data
    }
}
