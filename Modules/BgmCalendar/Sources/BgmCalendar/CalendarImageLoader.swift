// BgmCalendar
// Cover image loader with ImageIO downsampling, off-main-thread decoding,
// memory/disk caching, and in-flight request deduplication.

#if canImport(UIKit)
import BgmCore
import Foundation
import ImageIO
import UIKit

/// Loads, downsamples, decodes, and caches cover images for calendar cards.
final class CalendarImageLoader: @unchecked Sendable {
    static let shared = CalendarImageLoader()

    private static let defaultMaxPixelSize = 480

    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 250
        cache.totalCostLimit = 60 * 1024 * 1024 // 60 MB of decoded bitmaps
        return cache
    }()

    private let session: URLSession
    private let userAgent: String
    private let coordinator = InFlightCoordinator()

    init(
        session: URLSession? = nil,
        userAgent: String = CalendarClient.defaultUserAgent
    ) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.urlCache = URLCache(
                memoryCapacity: 20 * 1024 * 1024,
                diskCapacity: 150 * 1024 * 1024,
                diskPath: "BgmCalendarCoverCache"
            )
            configuration.requestCachePolicy = .returnCacheDataElseLoad
            configuration.httpMaximumConnectionsPerHost = 6
            self.session = URLSession(configuration: configuration)
        }
        self.userAgent = userAgent
    }

    /// Synchronously returns a decoded cached image matching `url` and `targetSize`.
    func cachedImage(for url: URL, targetSize: CGSize, scale: CGFloat) -> UIImage? {
        let maxPixelSize = Self.maxPixelSize(for: targetSize, scale: scale)
        let key = Self.cacheKey(for: url, maxPixelSize: maxPixelSize)
        return cache.object(forKey: key as NSString)
    }

    /// Downloads, downsamples, and decodes an image off the main thread.
    /// Concurrent requests for the same URL and size share a single task and
    /// cancel only when all waiters cancel.
    func loadImage(
        from url: URL,
        targetSize: CGSize,
        scale: CGFloat,
        priority: TaskPriority = .userInitiated
    ) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let maxPixelSize = Self.maxPixelSize(for: targetSize, scale: scale)
        let key = Self.cacheKey(for: url, maxPixelSize: maxPixelSize)
        if let cached = cache.object(forKey: key as NSString) {
            return cached
        }

        let token = UUID()
        let task = await coordinator.acquire(key: key, token: token) { [weak self] in
            Task.detached(priority: priority) { [weak self] in
                guard let self else { return nil }
                return await self.fetchAndDecode(
                    url: url,
                    maxPixelSize: maxPixelSize,
                    scale: scale,
                    cacheKey: key
                )
            }
        }

        return await withTaskCancellationHandler {
            let image = await task.value
            await coordinator.release(key: key, token: token)
            return image
        } onCancel: {
            Task {
                await coordinator.release(key: key, token: token)
            }
        }
    }

    private func fetchAndDecode(
        url: URL,
        maxPixelSize: Int,
        scale: CGFloat,
        cacheKey: String
    ) async -> UIImage? {
        var request = URLRequest(url: URLRewriteCenter.rewrite(url))
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard !Task.isCancelled else { return nil }
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode)
            else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                BgmCalendar.logger.w("Cover image request returned HTTP \(code): \(url.absoluteString)")
                return nil
            }

            guard !Task.isCancelled,
                  let image = Self.downsampleAndDecode(
                      data: data,
                      maxPixelSize: maxPixelSize,
                      scale: scale
                  )
            else {
                if !Task.isCancelled {
                    BgmCalendar.logger.w("Failed to decode cover image (\(data.count) bytes): \(url.absoluteString)")
                }
                return nil
            }

            let cost = Self.decodedByteCost(of: image)
            cache.setObject(image, forKey: cacheKey as NSString, cost: cost)
            return image
        } catch {
            if !Task.isCancelled, (error as NSError).code != NSURLErrorCancelled {
                BgmCalendar.logger.v("Cover image download failed (\(url.absoluteString)): \(error.localizedDescription)")
            }
            return nil
        }
    }

    private static func maxPixelSize(for targetSize: CGSize, scale: CGFloat) -> Int {
        let longestSide = max(targetSize.width, targetSize.height)
        guard longestSide > 0 else { return defaultMaxPixelSize }
        let effectiveScale = scale > 0 ? scale : 2.0
        return max(Int(ceil(longestSide * effectiveScale)), 64)
    }

    private static func cacheKey(for url: URL, maxPixelSize: Int) -> String {
        "\(url.absoluteString)#\(maxPixelSize)"
    }

    private static func downsampleAndDecode(
        data: Data,
        maxPixelSize: Int,
        scale: CGFloat
    ) -> UIImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
        ]
        if let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) {
            let thumbnailOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                thumbnailOptions as CFDictionary
            ) {
                return UIImage(cgImage: cgImage, scale: scale > 0 ? scale : 1.0, orientation: .up)
            }
        }

        // Fallback to UIKit off-screen decoding if ImageIO cannot create a thumbnail.
        return UIImage(data: data)?.preparingForDisplay()
    }

    private static func decodedByteCost(of image: UIImage) -> Int {
        if let cgImage = image.cgImage {
            return cgImage.bytesPerRow * cgImage.height
        }
        let pixels = Int(image.size.width * image.scale) * Int(image.size.height * image.scale)
        return max(pixels * 4, 1)
    }
}

/// Deduplicates concurrent image requests per cache key and cancels the
/// underlying task only once every waiter has finished or been canceled.
private actor InFlightCoordinator {
    private struct Entry {
        let task: Task<UIImage?, Never>
        var tokens: Set<UUID>
    }

    private var entries: [String: Entry] = [:]

    func acquire(
        key: String,
        token: UUID,
        create: @Sendable () -> Task<UIImage?, Never>
    ) -> Task<UIImage?, Never> {
        if var entry = entries[key] {
            entry.tokens.insert(token)
            entries[key] = entry
            return entry.task
        }
        let task = create()
        entries[key] = Entry(task: task, tokens: [token])
        return task
    }

    func release(key: String, token: UUID) {
        guard var entry = entries[key] else { return }
        guard entry.tokens.remove(token) != nil else { return }
        if entry.tokens.isEmpty {
            entries.removeValue(forKey: key)
            entry.task.cancel()
        } else {
            entries[key] = entry
        }
    }
}
#endif
