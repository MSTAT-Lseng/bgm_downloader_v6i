import BgmCore
import Foundation
import XCTest
@testable import BgmDownload

final class BgmDownloadTests: XCTestCase {
    func testParseMasterPlaylistSelectsVariants() throws {
        let m3u8 = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
        low/index.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1920x1080
        high/index.m3u8
        """
        let baseURL = URL(string: "https://example.com/videos/master.m3u8")!
        let parsed = try HLSPlaylistParser.parse(text: m3u8, baseURL: baseURL)

        guard case .master(let variants) = parsed else {
            return XCTFail("Expected master playlist")
        }
        XCTAssertEqual(variants.count, 2)
        XCTAssertEqual(variants[1].bandwidth, 2_400_000)
        XCTAssertEqual(variants[1].uri.absoluteString, "https://example.com/videos/high/index.m3u8")
    }

    func testParseMediaPlaylistWithAES128AndInitMap() throws {
        let m3u8 = """
        #EXTM3U
        #EXT-X-MEDIA-SEQUENCE:5
        #EXT-X-MAP:URI="init.mp4"
        #EXT-X-KEY:METHOD=AES-128,URI="enc.key"
        #EXTINF:4.0,
        seg0.ts
        #EXT-X-KEY:METHOD=AES-128,URI="enc2.key",IV=0x0000000000000000000000000000000A
        #EXT-X-DISCONTINUITY
        #EXTINF:4.0,
        seg1.ts
        #EXT-X-ENDLIST
        """
        let baseURL = URL(string: "https://example.com/stream/index.m3u8")!
        let parsed = try HLSPlaylistParser.parse(text: m3u8, baseURL: baseURL)

        guard case .media(let segments, let initMap) = parsed else {
            return XCTFail("Expected media playlist")
        }
        XCTAssertEqual(initMap?.uri.absoluteString, "https://example.com/stream/init.mp4")
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0].sequenceNumber, 5)
        XCTAssertEqual(segments[0].key?.uri?.absoluteString, "https://example.com/stream/enc.key")
        XCTAssertEqual(segments[0].key?.resolvedIV(for: 5), Data([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5]))
        XCTAssertTrue(segments[1].hasDiscontinuity)
        XCTAssertEqual(segments[1].key?.resolvedIV(for: 6), Data([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 10]))
    }

    func testParseMediaPlaylistRejectsLiveStream() {
        let m3u8 = """
        #EXTM3U
        #EXTINF:4.0,
        live0.ts
        """
        let baseURL = URL(string: "https://example.com/live.m3u8")!
        XCTAssertThrowsError(try HLSPlaylistParser.parse(text: m3u8, baseURL: baseURL)) { error in
            XCTAssertEqual(error as? DownloadError, .liveStreamUnsupported)
        }
    }

    @MainActor
    func testDownloadManagerFailureMappingAndDeduplication() async throws {
        let suite = "BgmDownloadTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("BgmDownloadTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let prefs = PlaybackPreferences(defaults: defaults)
        prefs.setMaxConcurrentDownloads(.one)

        let ep1 = DownloadCatalogEpisode(title: "第1集", playPageURL: URL(string: "https://example.com/ep1")!)
        let ep2 = DownloadCatalogEpisode(title: "第2集", playPageURL: URL(string: "https://example.com/ep2")!)

        let manager = DownloadManager(
            rootDirectoryURL: tempRoot,
            playbackPreferences: prefs,
            streamResolver: { _, url in
                if url.lastPathComponent == "ep1" {
                    return .requiresWebView
                }
                return .unresolved(nil)
            }
        )

        manager.enqueueBatch(
            seriesTitle: "测试番剧",
            sourcePackageName: "com.example.src",
            sourceName: "示例源",
            lineTitle: "线路1",
            episodes: [ep1, ep2]
        )
        // Enqueue duplicate ep1 while queued/active.
        manager.enqueueBatch(
            seriesTitle: "测试番剧",
            sourcePackageName: "com.example.src",
            sourceName: "示例源",
            lineTitle: "线路1",
            episodes: [ep1]
        )
        XCTAssertEqual(manager.tasks.count, 2)

        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(manager.tasks.count, 2)
        for task in manager.tasks {
            XCTAssertTrue(task.state.isFailed)
        }
    }
}
