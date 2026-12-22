// BgmSearch
// Lightweight cover image loader with ImageIO downsampling, off-main-thread decoding,
// and an in-memory cache.

#if canImport(UIKit)
import BgmCore
import Foundation
import ImageIO
import UIKit

/// Loads, downsamples, decodes, and caches cover images for search result rows.
final class SearchImageLoader: @unchecked Sendable {
    static let shared = SearchImageLoader()

    private static let defaultMaxPixelSize = 320

    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 150
        cache.totalCostLimit = 30 * 1024 * 1024 // 30 MB of decoded bitmaps
        return cache
    }()

    private let session: URLSession
    private let userAgent: String

    init(session: URLSession? = nil, userAgent: String = SearchClient.defaultUserAgent) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.urlCache = URLCache(
                memoryCapacity: 10 * 1024 * 1024,
                diskCapacity: 80 * 1024 * 1024,
                diskPath: "BgmSearchCoverCache"
            )
            configuration.requestCachePolicy = .returnCacheDataElseLoad
            configuration.httpMaximumConnectionsPerHost = 6
            self.session = URLSession(configuration: configuration)
        }
        self.userAgent = userAgent
    }

    /// Synchronously returns a decoded cached image matching `url` and `targetSize`.
    func cachedImage(for url: URL, targetSize: CGSize, scale: CGFloat) -> UIImage? {
        let key = Self.cacheKey(for: url, maxPixelSize: Self.maxPixelSize(for: targetSize, scale: scale))
        return cache.object(forKey: key as NSString)
    }

    /// Downloads, downsamples, and decodes an image off the main thread.
    func loadImage(from url: URL, targetSize: CGSize, scale: CGFloat) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let maxPixelSize = Self.maxPixelSize(for: targetSize, scale: scale)
        let key = Self.cacheKey(for: url, maxPixelSize: maxPixelSize)
        if let cached = cache.object(forKey: key as NSString) {
            return cached
        }

        var request = URLRequest(url: URLRewriteCenter.rewrite(url))
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard !Task.isCancelled else { return nil }
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode)
            else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                BgmSearch.logger.w("Cover image request returned HTTP \(code): \(url.absoluteString)")
                return nil
            }
            guard !Task.isCancelled,
                  let image = Self.downsampleAndDecode(data: data, maxPixelSize: maxPixelSize, scale: scale)
            else {
                return nil
            }
            cache.setObject(image, forKey: key as NSString, cost: Self.decodedByteCost(of: image))
            return image
        } catch {
            if !Task.isCancelled, (error as NSError).code != NSURLErrorCancelled {
                BgmSearch.logger.v("Cover image download failed (\(url.absoluteString)): \(error.localizedDescription)")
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
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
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
#endif
