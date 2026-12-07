// BgmCalendar
// Lightweight in-memory cover image loader for calendar cards.

#if canImport(UIKit)
import Foundation
import UIKit

/// Loads and caches cover images in memory for calendar subject cards.
final class CalendarImageLoader: @unchecked Sendable {
    static let shared = CalendarImageLoader()

    private let cache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 200
        return cache
    }()

    private let session: URLSession
    private let userAgent: String

    init(
        session: URLSession = .shared,
        userAgent: String = CalendarClient.defaultUserAgent
    ) {
        self.session = session
        self.userAgent = userAgent
    }

    func cachedImage(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func loadImage(from url: URL) async -> UIImage? {
        let key = url as NSURL
        if let cached = cache.object(forKey: key) {
            return cached
        }

        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard !Task.isCancelled,
                  let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode),
                  let image = UIImage(data: data)
            else {
                return nil
            }
            cache.setObject(image, forKey: key)
            return image
        } catch {
            return nil
        }
    }
}
#endif
