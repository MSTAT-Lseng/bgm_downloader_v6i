import Foundation

/// Serializable HTTP cookie stored in a source module's persistent store.
public struct SourceStoredCookie: Codable, Equatable, Sendable {
    public let name: String
    public let value: String
    public let domain: String
    public let path: String
    public let expiresAt: Date?
    public let isSecure: Bool
    public let isHTTPOnly: Bool

    public init(
        name: String,
        value: String,
        domain: String = "",
        path: String = "/",
        expiresAt: Date? = nil,
        isSecure: Bool = false,
        isHTTPOnly: Bool = false
    ) {
        self.name = name
        self.value = value
        self.domain = Self.normalizeDomain(domain)
        self.path = path.isEmpty ? "/" : path
        self.expiresAt = expiresAt
        self.isSecure = isSecure
        self.isHTTPOnly = isHTTPOnly
    }

    public init(httpCookie: HTTPCookie) {
        self.init(
            name: httpCookie.name,
            value: httpCookie.value,
            domain: httpCookie.domain,
            path: httpCookie.path,
            expiresAt: httpCookie.expiresDate,
            isSecure: httpCookie.isSecure,
            isHTTPOnly: httpCookie.isHTTPOnly
        )
    }

    public func isExpired(at date: Date = Date()) -> Bool {
        if let expiresAt {
            return expiresAt <= date
        }
        return false
    }

    /// Checks whether this cookie applies to `url` at `now`.
    /// Cookies saved without an explicit domain act as module-wide cookies and match any URL within the module.
    public func matches(url: URL?, at now: Date = Date()) -> Bool {
        if isExpired(at: now) {
            return false
        }
        guard let url else {
            return true
        }
        if isSecure && url.scheme?.lowercased() != "https" {
            return false
        }
        if !domain.isEmpty {
            guard let host = url.host?.lowercased() else { return false }
            if host != domain && !host.hasSuffix("." + domain) {
                return false
            }
        }
        let urlPath = url.path.isEmpty ? "/" : url.path
        if path != "/" && !urlPath.hasPrefix(path) {
            return false
        }
        return true
    }

    /// Converts back to `HTTPCookie` when domain is available (or using `fallbackURL`'s host).
    public func toHTTPCookie(fallbackURL: URL? = nil) -> HTTPCookie? {
        let resolvedDomain = !domain.isEmpty ? domain : (fallbackURL?.host ?? "")
        guard !resolvedDomain.isEmpty else { return nil }

        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: resolvedDomain,
            .path: path,
        ]
        if let expiresAt {
            properties[.expires] = expiresAt
        }
        if isSecure {
            properties[.secure] = "TRUE"
        }
        return HTTPCookie(properties: properties)
    }

    static func normalizeDomain(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while trimmed.hasPrefix(".") {
            trimmed.removeFirst()
        }
        return trimmed
    }
}

/// Manages per-source persistent stores on disk so all features of a given `packageName`
/// share one consistent, isolated storage space.
public final class SourceStorageRegistry: @unchecked Sendable {
    public static let shared = SourceStorageRegistry()

    public static let defaultDirectoryURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("BgmDownloader/SourceStorage", isDirectory: true)
    }()

    public let directoryURL: URL
    private let lock = NSLock()
    private var stores: [String: SourcePersistentStore] = [:]

    public init(directoryURL: URL = SourceStorageRegistry.defaultDirectoryURL) {
        self.directoryURL = directoryURL
    }

    /// Returns the shared `SourcePersistentStore` for `packageName`, creating or loading it if needed.
    public func store(forPackageName packageName: String) throws -> SourcePersistentStore {
        lock.lock()
        defer { lock.unlock() }

        if let existing = stores[packageName] {
            return existing
        }
        let fileURL = Self.storageFileURL(forPackageName: packageName, in: directoryURL)
        let created = try SourcePersistentStore(packageName: packageName, fileURL: fileURL)
        stores[packageName] = created
        return created
    }

    /// Deletes both cached state and the backing JSON file for `packageName`.
    public func removeStorage(forPackageName packageName: String) throws {
        let store: SourcePersistentStore? = {
            lock.lock()
            defer { lock.unlock() }
            return stores.removeValue(forKey: packageName)
        }()
        if let store {
            try store.eraseAllFromDisk()
        } else {
            let fileURL = Self.storageFileURL(forPackageName: packageName, in: directoryURL)
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
        }
    }

    public static func storageFileURL(forPackageName packageName: String, in directoryURL: URL) -> URL {
        let safeFileName = packageName
            .unicodeScalars
            .map { scalar -> String in
                if CharacterSet.alphanumerics.contains(scalar) || scalar == "." || scalar == "_" || scalar == "-" {
                    return String(scalar)
                }
                return "_"
            }
            .joined()
        return directoryURL.appendingPathComponent("\(safeFileName).json", isDirectory: false)
    }
}

/// Thread-safe, file-backed persistent storage dedicated to a single search source (`packageName`).
///
/// Every feature within the same module (`search`, `episodes`, `video`, and extensions)
/// reads and writes the exact same key-value entries and cookie jar.
public final class SourcePersistentStore: @unchecked Sendable {
    private struct DiskPayload: Codable {
        var values: [String: SourceValue]
        var cookies: [SourceStoredCookie]
        var headlessWebViewAuthorization: SourceHeadlessWebViewAuthorization?
    }

    public let packageName: String
    public let fileURL: URL

    private let lock = NSLock()
    private var payload: DiskPayload

    public init(packageName: String, fileURL: URL) throws {
        self.packageName = packageName
        self.fileURL = fileURL
        self.payload = try Self.loadPayload(at: fileURL)
    }

    // MARK: - Key-Value Storage API

    public func value(forKey key: String) -> SourceValue? {
        lock.lock()
        defer { lock.unlock() }
        return payload.values[key]
    }

    public func hasValue(forKey key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return payload.values[key] != nil
    }

    public func keys() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return payload.values.keys.sorted()
    }

    public func allValues() -> [String: SourceValue] {
        lock.lock()
        defer { lock.unlock() }
        return payload.values
    }

    public func setValue(_ value: SourceValue, forKey key: String) throws {
        lock.lock()
        defer { lock.unlock() }
        if value.isNull {
            payload.values.removeValue(forKey: key)
        } else {
            payload.values[key] = value
        }
        try persistLocked()
    }

    public func removeValue(forKey key: String) throws {
        lock.lock()
        defer { lock.unlock() }
        payload.values.removeValue(forKey: key)
        try persistLocked()
    }

    public func clearValues() throws {
        lock.lock()
        defer { lock.unlock() }
        payload.values.removeAll()
        try persistLocked()
    }

    // MARK: - Cookie Jar API

    /// Returns all non-expired cookies, optionally filtered to those matching `url`.
    public func cookies(matching url: URL? = nil, now: Date = Date()) -> [SourceStoredCookie] {
        lock.lock()
        defer { lock.unlock() }
        return payload.cookies.filter { $0.matches(url: url, at: now) }
    }

    /// Returns a name -> value dictionary of non-expired cookies (matching `url` when supplied).
    public func cookieDictionary(matching url: URL? = nil, now: Date = Date()) -> [String: String] {
        var result: [String: String] = [:]
        for cookie in cookies(matching: url, now: now) {
            result[cookie.name] = cookie.value
        }
        return result
    }

    /// Formats matching cookies into an HTTP `Cookie` request header string (`"a=1; b=2"`), or `nil` when empty.
    public func cookieHeader(for url: URL? = nil, now: Date = Date()) -> String? {
        let dict = cookieDictionary(matching: url, now: now)
        guard !dict.isEmpty else { return nil }
        return dict
            .sorted(by: { $0.key < $1.key })
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "; ")
    }

    /// Inserts or updates a single cookie and persists to disk.
    public func upsertCookie(_ cookie: SourceStoredCookie, now: Date = Date()) throws {
        try upsertCookies([cookie], now: now)
    }

    /// Inserts or updates multiple cookies (e.g. extracted from `WKWebView` or HTTP `Set-Cookie` headers).
    public func upsertCookies(_ incoming: [SourceStoredCookie], now: Date = Date()) throws {
        guard !incoming.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }

        // Prune already-expired cookies first.
        payload.cookies.removeAll { $0.isExpired(at: now) }

        for cookie in incoming {
            payload.cookies.removeAll {
                $0.name == cookie.name && $0.domain == cookie.domain && $0.path == cookie.path
            }
            if !cookie.isExpired(at: now) {
                payload.cookies.append(cookie)
            }
        }
        try persistLocked()
    }

    /// Convenience for saving Foundation `HTTPCookie` instances directly (e.g. from `WKHTTPCookieStore`).
    public func saveHTTPCookies(_ httpCookies: [HTTPCookie], now: Date = Date()) throws {
        let converted = httpCookies.map(SourceStoredCookie.init(httpCookie:))
        try upsertCookies(converted, now: now)
    }

    /// Removes cookies matching `name` (and optional `domain`).
    public func removeCookie(named name: String, domain: String? = nil) throws {
        lock.lock()
        defer { lock.unlock() }
        let normalizedDomain = domain.map(SourceStoredCookie.normalizeDomain)
        payload.cookies.removeAll { cookie in
            guard cookie.name == name else { return false }
            if let normalizedDomain, !normalizedDomain.isEmpty {
                return cookie.domain == normalizedDomain
            }
            return true
        }
        try persistLocked()
    }

    /// Clears all stored cookies for this source module.
    public func clearCookies() throws {
        lock.lock()
        defer { lock.unlock() }
        payload.cookies.removeAll()
        try persistLocked()
    }

    // MARK: - Headless WebView Authorization API

    /// Returns the persisted per-module authorization state for invoking the headless WebView.
    public func headlessWebViewAuthorization() -> SourceHeadlessWebViewAuthorization {
        lock.lock()
        defer { lock.unlock() }
        return payload.headlessWebViewAuthorization ?? .notDetermined
    }

    /// Persists the user's headless WebView authorization decision for this module.
    public func setHeadlessWebViewAuthorization(_ authorization: SourceHeadlessWebViewAuthorization) throws {
        lock.lock()
        defer { lock.unlock() }
        payload.headlessWebViewAuthorization = (authorization == .notDetermined) ? nil : authorization
        try persistLocked()
    }

    /// Resets the persisted headless WebView authorization decision back to `.notDetermined`.
    public func resetHeadlessWebViewAuthorization() throws {
        try setHeadlessWebViewAuthorization(.notDetermined)
    }

    /// Clears both key-value entries and cookies and removes the backing file.
    public func eraseAllFromDisk() throws {
        lock.lock()
        defer { lock.unlock() }
        payload = DiskPayload(values: [:], cookies: [], headlessWebViewAuthorization: nil)
        if FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                try FileManager.default.removeItem(at: fileURL)
            } catch {
                throw SourceParserError.storageFailure(error.localizedDescription)
            }
        }
    }

    // MARK: - Disk I/O

    private static func loadPayload(at fileURL: URL) throws -> DiskPayload {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return DiskPayload(values: [:], cookies: [], headlessWebViewAuthorization: nil)
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw SourceParserError.storageFailure(error.localizedDescription)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(DiskPayload.self, from: data)
        } catch {
            throw SourceParserError.storageFailure("Corrupted storage file '\(fileURL.lastPathComponent)': \(error.localizedDescription)")
        }
    }

    private func persistLocked() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        let data: Data
        do {
            data = try encoder.encode(payload)
        } catch {
            throw SourceParserError.storageFailure(error.localizedDescription)
        }

        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: fileURL, options: .atomic)
        } catch {
            throw SourceParserError.storageFailure(error.localizedDescription)
        }
    }
}
