#if canImport(UIKit)
import BgmCore
import Foundation
import ImageIO
import UIKit

/// Asynchronous loader and memory cache for search source icons (both extracted local icon files and remote URLs).
final class SourceIconLoader: @unchecked Sendable {
    static let shared = SourceIconLoader()

    private let cache = NSCache<NSString, UIImage>()
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
        cache.countLimit = 128
    }

    func cachedImage(for record: InstalledSourceRecord) -> UIImage? {
        cache.object(forKey: cacheKey(for: record))
    }

    func invalidate(packageName: String) {
        // Clear all cached keys prefixed by packageName so updated icons appear immediately.
        cache.removeAllObjects()
    }

    func loadIcon(
        for record: InstalledSourceRecord,
        from store: SourceModuleStore,
        pointSize: CGSize = CGSize(width: 52, height: 52),
        scale: CGFloat = 3.0
    ) async -> UIImage? {
        let key = cacheKey(for: record)
        if let hit = cache.object(forKey: key) {
            return hit
        }

        if record.localIconFileName != nil,
           let localBytes = try? await store.localIconData(forPackageName: record.packageName),
           let decoded = Self.downsample(data: localBytes, pointSize: pointSize, scale: scale) {
            cache.setObject(decoded, forKey: key)
            return decoded
        }

        if let remoteURL = Self.upgradedHTTPSURL(from: record.remoteIconURL) {
            var request = URLRequest(url: URLRewriteCenter.rewrite(remoteURL), cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 15)
            request.setValue("BgmDownloader/6.0.1 (m20.bgm.downloader.v5; iOS)", forHTTPHeaderField: "User-Agent")
            if let (data, response) = try? await session.data(for: request),
               let http = response as? HTTPURLResponse,
               (200..<300).contains(http.statusCode),
               let decoded = Self.downsample(data: data, pointSize: pointSize, scale: scale) {
                cache.setObject(decoded, forKey: key)
                return decoded
            }
        }

        return nil
    }

    private func cacheKey(for record: InstalledSourceRecord) -> NSString {
        "\(record.packageName):\(record.versionCode):\(Int(record.updatedAt.timeIntervalSince1970))" as NSString
    }

    private static func upgradedHTTPSURL(from url: URL?) -> URL? {
        guard let url else { return nil }
        if url.scheme?.lowercased() == "http",
           var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.scheme = "https"
            return components.url ?? url
        }
        return url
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
