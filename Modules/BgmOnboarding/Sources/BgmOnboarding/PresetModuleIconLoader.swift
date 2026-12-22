// BgmOnboarding
// Asynchronous image loader and cache for recommended module icons.

#if canImport(UIKit)
import BgmCore
import Foundation
import ImageIO
import UIKit

final class PresetModuleIconLoader: @unchecked Sendable {
    static let shared = PresetModuleIconLoader()

    private let cache = NSCache<NSString, UIImage>()
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
        cache.countLimit = 64
    }

    func cachedImage(for url: URL) -> UIImage? {
        cache.object(forKey: url.absoluteString as NSString)
    }

    func loadIcon(
        from url: URL,
        pointSize: CGSize = CGSize(width: 44, height: 44),
        scale: CGFloat = 3.0
    ) async -> UIImage? {
        let key = url.absoluteString as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }

        var request = URLRequest(
            url: URLRewriteCenter.rewrite(url),
            cachePolicy: .returnCacheDataElseLoad,
            timeoutInterval: 15
        )
        request.setValue("BgmDownloader/6.0.1 (m20.bgm.downloader.v5; iOS)", forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let decoded = Self.downsample(data: data, pointSize: pointSize, scale: scale) else {
            return nil
        }

        cache.setObject(decoded, forKey: key)
        return decoded
    }

    private static func downsample(data: Data, pointSize: CGSize, scale: CGFloat) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return UIImage(data: data)
        }
        let maxDimension = max(pointSize.width, pointSize.height) * max(scale, 1.0)
        let downsampleOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, Int(maxDimension.rounded(.up))),
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, downsampleOptions as CFDictionary) {
            return UIImage(cgImage: cgImage)
        }
        return UIImage(data: data)
    }
}
#endif
