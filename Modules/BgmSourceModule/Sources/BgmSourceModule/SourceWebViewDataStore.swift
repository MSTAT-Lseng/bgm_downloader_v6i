#if canImport(UIKit) && canImport(WebKit)
import Foundation
import UIKit
import WebKit

/// Global persistent WebView data store shared across source browser WebViews.
///
/// Storage is independent of individual search source modules and isolated from
/// `SourcePersistentStore` and `HTTPCookieStorage.shared`.
@MainActor
public final class SourceWebViewDataStore {
    public static let shared = SourceWebViewDataStore()

    private static let storeIdentifier = UUID(uuidString: "9C4B8B5A-6E2D-4C1F-9A7B-3F8E5D2C1B4A")!

    public static let defaultSessionStorageFileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("BgmDownloader/WebViewStorage/session_storage.json", isDirectory: false)
    }()

    static let sessionStorageMessageHandlerName = "bgmSessionStorage"

    static let sessionStorageCaptureScript = """
    (function () {
        try {
            var origin = window.location && window.location.origin;
            if (!origin || origin === 'null' || (origin.indexOf('http://') !== 0 && origin.indexOf('https://') !== 0)) {
                return null;
            }
            var storage = window.sessionStorage;
            if (!storage) {
                return null;
            }
            var entries = {};
            for (var i = 0; i < storage.length; i++) {
                var key = storage.key(i);
                if (key !== null) {
                    entries[key] = storage.getItem(key) || '';
                }
            }
            return { origin: origin, entries: entries };
        } catch (e) {
            return null;
        }
    })();
    """

    public let websiteDataStore: WKWebsiteDataStore
    private let sessionStorageFileURL: URL
    private var sessionStorageByOrigin: [String: [String: String]]

    public init(
        websiteDataStore: WKWebsiteDataStore? = nil,
        sessionStorageFileURL: URL = SourceWebViewDataStore.defaultSessionStorageFileURL
    ) {
        if let websiteDataStore {
            self.websiteDataStore = websiteDataStore
        } else if #available(iOS 17.0, *) {
            self.websiteDataStore = WKWebsiteDataStore(forIdentifier: Self.storeIdentifier)
        } else {
            self.websiteDataStore = .default()
        }
        self.sessionStorageFileURL = sessionStorageFileURL
        self.sessionStorageByOrigin = Self.loadSessionStorage(from: sessionStorageFileURL)
    }

    // MARK: - Persistent sessionStorage

    static func isSupportedOrigin(_ origin: String) -> Bool {
        origin != "null" && (origin.hasPrefix("http://") || origin.hasPrefix("https://"))
    }

    func sessionStorageSnapshots(excluding origins: Set<String>) -> [String: [String: String]] {
        sessionStorageByOrigin.filter { origin, entries in
            !origins.contains(origin) && !entries.isEmpty
        }
    }

    func saveSessionStorage(_ entries: [String: String], forOrigin origin: String) {
        guard Self.isSupportedOrigin(origin) else { return }
        if entries.isEmpty {
            guard sessionStorageByOrigin.removeValue(forKey: origin) != nil else { return }
        } else {
            if sessionStorageByOrigin[origin] == entries { return }
            sessionStorageByOrigin[origin] = entries
        }
        persistSessionStorage()
    }

    func makeSessionStorageUserScript(excludingHydratedOrigins hydratedOrigins: Set<String>) -> WKUserScript {
        let snapshots = sessionStorageSnapshots(excluding: hydratedOrigins)
        let jsonLiteral: String
        if let data = try? JSONSerialization.data(withJSONObject: snapshots, options: [.sortedKeys]),
           let raw = String(data: data, encoding: .utf8) {
            jsonLiteral = raw
                .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
                .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        } else {
            jsonLiteral = "{}"
        }

        let handlerName = Self.sessionStorageMessageHandlerName
        let source = """
        (function () {
            var snapshots = \(jsonLiteral);
            function currentValidOrigin() {
                var origin = window.location && window.location.origin;
                if (!origin || origin === 'null' || (origin.indexOf('http://') !== 0 && origin.indexOf('https://') !== 0)) {
                    return null;
                }
                return origin;
            }
            function postMessage(payload) {
                try {
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(handlerName)) {
                        window.webkit.messageHandlers.\(handlerName).postMessage(payload);
                    }
                } catch (e) {}
            }
            var origin = currentValidOrigin();
            if (!origin) {
                return;
            }
            try {
                var storage = window.sessionStorage;
                var saved = snapshots[origin];
                if (saved && storage && storage.length === 0) {
                    var keys = Object.keys(saved);
                    for (var i = 0; i < keys.length; i++) {
                        storage.setItem(keys[i], saved[keys[i]]);
                    }
                }
            } catch (e) {}
            postMessage({ type: 'hydrated', origin: origin });

            function save() {
                var currentOrigin = currentValidOrigin();
                if (!currentOrigin) {
                    return;
                }
                try {
                    var storage = window.sessionStorage;
                    if (!storage) {
                        return;
                    }
                    var entries = {};
                    for (var i = 0; i < storage.length; i++) {
                        var key = storage.key(i);
                        if (key !== null) {
                            entries[key] = storage.getItem(key) || '';
                        }
                    }
                    postMessage({ type: 'save', origin: currentOrigin, entries: entries });
                } catch (e) {}
            }
            window.addEventListener('pagehide', save, true);
            document.addEventListener('visibilitychange', function () {
                if (document.visibilityState === 'hidden') {
                    save();
                }
            }, true);
        })();
        """

        return WKUserScript(
            source: source,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .defaultClient
        )
    }

    // MARK: - Global Cleanup

    /// Clears all persisted global WebView cookies, localStorage, IndexedDB, sessionStorage, and caches.
    public func clearAllData() async throws {
        sessionStorageByOrigin.removeAll()
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: sessionStorageFileURL.path) {
            try fileManager.removeItem(at: sessionStorageFileURL)
        }

        let cookieStore = websiteDataStore.httpCookieStore
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            cookieStore.getAllCookies { cookies in
                guard !cookies.isEmpty else {
                    continuation.resume()
                    return
                }
                let group = DispatchGroup()
                for cookie in cookies {
                    group.enter()
                    cookieStore.delete(cookie) {
                        group.leave()
                    }
                }
                group.notify(queue: .main) {
                    continuation.resume()
                }
            }
        }

        let dataStore = websiteDataStore
        let allTypes = WKWebsiteDataStore.allWebsiteDataTypes()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            dataStore.removeData(ofTypes: allTypes, modifiedSince: .distantPast) {
                continuation.resume()
            }
        }

        BgmSourceModule.logger.i("Cleared global WebView cache and website data")
    }

    // MARK: - Disk I/O

    private static func loadSessionStorage(from fileURL: URL) -> [String: [String: String]] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return [:]
        }
        do {
            let data = try Data(contentsOf: fileURL)
            return try JSONDecoder().decode([String: [String: String]].self, from: data)
        } catch {
            BgmSourceModule.logger.w(
                "Failed to load persisted WebView sessionStorage from \(fileURL.path): \(error.localizedDescription)"
            )
            return [:]
        }
    }

    private func persistSessionStorage() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(sessionStorageByOrigin)
            let directory = sessionStorageFileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: sessionStorageFileURL, options: .atomic)
        } catch {
            BgmSourceModule.logger.e("Failed to persist WebView sessionStorage", error: error)
        }
    }
}
#endif
