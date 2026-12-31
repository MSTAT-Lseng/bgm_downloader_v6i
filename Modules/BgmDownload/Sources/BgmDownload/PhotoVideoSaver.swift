// BgmDownload
// Prepares a Photos-compatible copy without modifying the downloaded video.

#if canImport(UIKit)
import AVFoundation
import Photos
import UIKit

enum PhotoVideoSaver {
    enum Progress: Sendable {
        case remuxing(Int)
        case transcoding(Int)
        case saving
    }

    static func save(
        _ source: URL,
        onProgress: @escaping @MainActor @Sendable (Progress) -> Void
    ) async throws {
        let stream = try HLSTSMuxer.probeTransportStream(at: source)
        let streamExtensions = ["ts", "m2ts", "mts", "m2t", "mp2t", "m4s", "m3u8"]
        if stream == nil, !streamExtensions.contains(source.pathExtension.lowercased()),
           UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(source.path) {
            try await addToPhotos(source)
            return
        }

        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("BgmPhotos-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }

        // AVFoundation cannot open every standalone transport stream. Try lossless
        // remuxing first, then re-encode from the best readable input if needed.
        var input = source
        if let stream {
            await onProgress(.remuxing(0))
            let remuxed = directory.appendingPathComponent("remuxed.mp4")
            do {
                try await HLSTSMuxer.remuxTransportStream(stream, to: remuxed) {
                    await onProgress(.remuxing($0))
                }
                input = remuxed
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                BgmDownload.logger.w("Photos remux failed, trying AVFoundation export", error: error)
                try? fm.removeItem(at: remuxed)
            }
        }

        if input == source || !UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(input.path) {
            let output = directory.appendingPathComponent("converted.mp4")
            try await transcode(input, to: output, onProgress: onProgress)
            guard UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(output.path) else {
                throw DownloadError.muxingFailed("转换后的视频仍不受系统相册支持")
            }
            input = output
        }

        await onProgress(.saving)
        try await addToPhotos(input)
    }

    private static func transcode(
        _ input: URL,
        to output: URL,
        onProgress: @escaping @MainActor @Sendable (Progress) -> Void
    ) async throws {
        await onProgress(.transcoding(0))
        let asset = AVURLAsset(url: input)
        guard try await !asset.loadTracks(withMediaType: .video).isEmpty,
              let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality),
              session.supportedFileTypes.contains(.mp4) else {
            throw DownloadError.muxingFailed("系统无法将此视频转换为 MP4")
        }
        session.outputURL = output
        session.outputFileType = .mp4

        let monitor = Task {
            var lastPercent = 0
            while !Task.isCancelled {
                try await Task.sleep(nanoseconds: 250_000_000)
                let percent = Int(session.progress * 100)
                if percent > lastPercent {
                    await onProgress(.transcoding(percent))
                    lastPercent = percent
                }
            }
        }
        await session.export()
        monitor.cancel()
        _ = await monitor.result
        guard session.status == .completed else {
            throw session.error ?? DownloadError.muxingFailed("视频转换失败")
        }
    }

    private static func addToPhotos(_ url: URL) async throws {
        try Task.checkCancellation()
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
        }
    }
}
#endif
