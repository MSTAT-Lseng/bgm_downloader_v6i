// BgmSettings
// Network client that fetches the remote app-update manifest.

import BgmCore
import BgmLogger
import Foundation

/// Reasons an update check can fail.
public enum AppUpdateError: Error, Equatable, LocalizedError {
    /// The configured manifest URL is missing or not an HTTP(S) URL.
    case invalidManifestURL(String)
    /// The server returned an HTTP status other than 2xx.
    case unexpectedStatusCode(Int)
    /// The response body was not valid JSON matching the manifest schema.
    case invalidManifest(String)
    /// The installed version string could not be parsed.
    case invalidCurrentVersion(String)
    /// The response body exceeded the accepted size.
    case responseTooLarge(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidManifestURL:
            return "更新地址无效。"
        case .unexpectedStatusCode(let status):
            return "更新服务器返回异常（HTTP \(status)）。"
        case .invalidManifest:
            return "更新配置格式不正确。"
        case .invalidCurrentVersion(let version):
            return "无法识别当前应用版本（\(version)）。"
        case .responseTooLarge(let limit):
            return "更新配置过大（超过 \(limit) 字节）。"
        }
    }
}

/// Fetches the remote update manifest and compares it against the installed app.
public struct AppUpdateClient: Sendable {
    /// Manifest URL published on the update server.
    public static let defaultManifestURL = URL(string: "https://mstat.top/bgm_downloader/update_v6/ios.json")!

    /// Maximum accepted manifest size, in bytes.
    public static let defaultMaxManifestBytes = 64 * 1024

    private static let logger = BgmLogger.module("BgmSettings")

    private let session: URLSession
    private let manifestURL: URL
    private let userAgent: String
    private let maxManifestBytes: Int

    public init(
        manifestURL: URL = AppUpdateClient.defaultManifestURL,
        session: URLSession = .shared,
        userAgent: String = "BgmDownloader (m20.bgm.downloader.v5; iOS)",
        maxManifestBytes: Int = AppUpdateClient.defaultMaxManifestBytes
    ) {
        self.manifestURL = manifestURL
        self.session = session
        self.userAgent = userAgent
        self.maxManifestBytes = maxManifestBytes
    }

    /// Fetches the manifest and reports whether a newer build is published.
    ///
    /// - Parameters:
    ///   - currentVersion: Installed marketing version, e.g. `"6.0.1"`.
    ///   - currentBuild: Installed build number, when available.
    @discardableResult
    public func checkForUpdate(
        currentVersion: String,
        currentBuild: Int?
    ) async throws -> AppUpdateCheckResult {
        guard let scheme = manifestURL.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw AppUpdateError.invalidManifestURL(manifestURL.absoluteString)
        }
        guard let installedVersion = AppVersion(parsing: currentVersion) else {
            throw AppUpdateError.invalidCurrentVersion(currentVersion)
        }

        Self.logger.i("Checking app update from \(manifestURL.absoluteString)")
        var request = URLRequest(
            url: URLRewriteCenter.rewrite(manifestURL),
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 20
        )
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            Self.logger.e("App update request failed", error: error)
            throw error
        }

        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateError.unexpectedStatusCode(-1)
        }
        guard (200..<300).contains(http.statusCode) else {
            Self.logger.w("App update endpoint returned HTTP \(http.statusCode)")
            throw AppUpdateError.unexpectedStatusCode(http.statusCode)
        }
        guard data.count <= maxManifestBytes else {
            throw AppUpdateError.responseTooLarge(maxManifestBytes)
        }

        let manifest: AppUpdateManifest
        do {
            manifest = try JSONDecoder().decode(AppUpdateManifest.self, from: data)
        } catch {
            Self.logger.e("Failed to decode app update manifest", error: error)
            throw AppUpdateError.invalidManifest(error.localizedDescription)
        }

        let result = compareAppUpdate(
            manifest: manifest,
            currentVersion: installedVersion,
            currentBuild: currentBuild
        )
        switch result {
        case .upToDate:
            Self.logger.i("App is up to date (remote \(manifest.version))")
        case .updateAvailable:
            Self.logger.i("App update available: \(manifest.version)")
        }
        return result
    }
}
