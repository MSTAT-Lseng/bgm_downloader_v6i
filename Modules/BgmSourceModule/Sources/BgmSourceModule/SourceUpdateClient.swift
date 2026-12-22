import BgmCore
import BgmSourceParser
import CryptoKit
import Foundation

/// Network client for downloading `.zip` source modules from remote URLs and checking/applying
/// updates declared via a module's `updateUrl` YAML manifest.
public struct SourceUpdateClient: Sendable {
    public typealias DataFetcher = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    public let maxZipBytes: Int
    public let userAgent: String
    private let fetcher: DataFetcher

    public init(
        session: URLSession = .shared,
        maxZipBytes: Int = 64 * 1024 * 1024,
        userAgent: String = "BgmDownloader/6.0.1 (m20.bgm.downloader.v5; iOS)"
    ) {
        self.maxZipBytes = maxZipBytes
        self.userAgent = userAgent
        self.fetcher = { request in
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw SourceModuleError.networkFailure("收到非 HTTP 响应。")
            }
            return (data, http)
        }
    }

    public init(
        maxZipBytes: Int = 64 * 1024 * 1024,
        userAgent: String = "BgmDownloader/6.0.1 (m20.bgm.downloader.v5; iOS)",
        fetcher: @escaping DataFetcher
    ) {
        self.maxZipBytes = maxZipBytes
        self.userAgent = userAgent
        self.fetcher = fetcher
    }

    // MARK: - Remote ZIP Download

    /// Downloads a `.zip` package from an `http://` or `https://` URL string.
    public func downloadZip(fromURLString rawURL: String) async throws -> Data {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = SourceURLResolver.resolve(trimmed, baseURL: nil),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw SourceModuleError.invalidURL(rawURL)
        }
        return try await downloadZip(from: url)
    }

    /// Downloads a `.zip` package from `url`.
    public func downloadZip(from url: URL) async throws -> Data {
        BgmSourceModule.logger.i("Downloading source ZIP from \(url.absoluteString)")
        var request = URLRequest(url: URLRewriteCenter.rewrite(url), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await fetcher(request)
        } catch let moduleErr as SourceModuleError {
            BgmSourceModule.logger.e("Failed to download source ZIP from \(url.absoluteString)", error: moduleErr)
            throw moduleErr
        } catch {
            BgmSourceModule.logger.e("Network error downloading source ZIP from \(url.absoluteString)", error: error)
            throw SourceModuleError.networkFailure(error.localizedDescription)
        }

        guard (200..<300).contains(response.statusCode) else {
            BgmSourceModule.logger.e("Source ZIP download failed with HTTP \(response.statusCode): \(url.absoluteString)")
            throw SourceModuleError.networkFailure("HTTP \(response.statusCode)")
        }
        guard !data.isEmpty else {
            BgmSourceModule.logger.e("Downloaded empty source ZIP from \(url.absoluteString)")
            throw SourceModuleError.networkFailure("下载的文件内容为空。")
        }
        guard data.count <= maxZipBytes else {
            BgmSourceModule.logger.w("Downloaded source ZIP exceeds limit (\(data.count) > \(maxZipBytes) bytes)")
            throw SourceModuleError.downloadSizeExceeded(maxZipBytes)
        }
        BgmSourceModule.logger.v("Downloaded source ZIP (\(data.count) bytes) from \(url.absoluteString)")
        return data
    }

    /// Downloads a `.zip` source package from `url`, verifies its cryptographic signature (when signed)
    /// and optional `expectedPackageName`, and installs or updates it in `store` (also enforcing
    /// publisher signature pinning when upgrading an installed module).
    @discardableResult
    public func downloadAndInstall(
        from url: URL,
        expectedPackageName: String? = nil,
        in store: SourceModuleStore
    ) async throws -> SourceInstallOutcome {
        let zipData = try await downloadZip(from: url)

        let downloadedPackage: SourcePackage
        do {
            downloadedPackage = try SourcePackage.load(
                fromZipData: zipData,
                validateCompatibility: true,
                verifyCryptographicSignature: true
            )
        } catch let parserError as SourceParserError {
            BgmSourceModule.logger.e("Failed to validate downloaded source ZIP from \(url.absoluteString)", error: parserError)
            throw SourceModuleError.parserError(parserError)
        }

        if let expectedPackageName, downloadedPackage.manifest.packageName != expectedPackageName {
            BgmSourceModule.logger.e(
                "Downloaded source packageName mismatch: expected '\(expectedPackageName)', got '\(downloadedPackage.manifest.packageName)'"
            )
            throw SourceModuleError.updatePackageNameMismatch(
                expected: expectedPackageName,
                actual: downloadedPackage.manifest.packageName
            )
        }

        return try await store.installOrUpdate(zipData: zipData)
    }

    // MARK: - Remote Update Check & Apply

    /// Fetches and evaluates the YAML update manifest at `record.updateURL`.
    public func checkForUpdate(
        for record: InstalledSourceRecord,
        currentParserVersion: SourceSemanticVersion = BgmSourceParser.semanticVersion
    ) async throws -> SourceUpdateCheckResult {
        guard let updateURL = record.updateURL else {
            throw SourceModuleError.updateURLNotConfigured(record.name)
        }
        BgmSourceModule.logger.i("Checking update for '\(record.packageName)' from \(updateURL.absoluteString)")

        var request = URLRequest(url: URLRewriteCenter.rewrite(updateURL), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-yaml, text/yaml, text/plain;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await fetcher(request)
        } catch let moduleErr as SourceModuleError {
            throw moduleErr
        } catch {
            throw SourceModuleError.networkFailure(error.localizedDescription)
        }

        guard (200..<300).contains(response.statusCode) else {
            throw SourceModuleError.networkFailure("更新接口返回 HTTP \(response.statusCode)。")
        }

        guard let yamlText = String(data: data, encoding: .utf8) else {
            throw SourceModuleError.invalidUpdateManifest("更新清单不是有效的 UTF-8 文本。")
        }

        let effectiveBaseURL = response.url ?? updateURL
        let remoteManifest = try SourceRemoteUpdateManifest.parse(
            yamlText: yamlText,
            baseUpdateURL: effectiveBaseURL
        )

        if let declaredPkg = remoteManifest.packageName, declaredPkg != record.packageName {
            throw SourceModuleError.updatePackageNameMismatch(
                expected: record.packageName,
                actual: declaredPkg
            )
        }

        if remoteManifest.versionCode <= record.versionCode {
            BgmSourceModule.logger.v("Source '\(record.packageName)' is up to date (v\(record.versionName))")
            return .upToDate(
                installed: record,
                remoteVersionName: remoteManifest.versionName,
                remoteVersionCode: remoteManifest.versionCode
            )
        }

        if let requiredRangeStr = remoteManifest.compatibleParserVersion,
           let requiredRange = SourceVersionRange(parsing: requiredRangeStr),
           !requiredRange.contains(currentParserVersion) {
            BgmSourceModule.logger.w(
                "Update v\(remoteManifest.versionName) for '\(record.packageName)' requires parser \(requiredRangeStr), current is \(currentParserVersion)"
            )
            return .incompatibleParserVersion(
                installed: record,
                remoteManifest: remoteManifest,
                currentParserVersion: currentParserVersion.description
            )
        }

        BgmSourceModule.logger.i("Update available for '\(record.packageName)': v\(record.versionName) -> v\(remoteManifest.versionName)")
        return .updateAvailable(installed: record, remoteManifest: remoteManifest)
    }

    /// Downloads the update `.zip` described by `remoteManifest`, verifies optional `sha256` and
    /// package identity/signature, and applies the update into `store`.
    @discardableResult
    public func performUpdate(
        for packageName: String,
        using remoteManifest: SourceRemoteUpdateManifest,
        in store: SourceModuleStore
    ) async throws -> SourceInstallOutcome {
        let zipData = try await downloadZip(from: remoteManifest.downloadURL)

        if let expectedHash = remoteManifest.sha256 {
            let actualHash = SHA256.hash(data: zipData)
                .map { String(format: "%02x", $0) }
                .joined()
            guard actualHash == expectedHash else {
                BgmSourceModule.logger.e("SHA-256 mismatch updating '\(packageName)': expected \(expectedHash), got \(actualHash)")
                throw SourceModuleError.updateDownloadHashMismatch(
                    expected: expectedHash,
                    actual: actualHash
                )
            }
        }

        // Pre-verify that the downloaded package targets the expected `packageName` before writing.
        let downloadedPackage: SourcePackage
        do {
            downloadedPackage = try SourcePackage.load(fromZipData: zipData)
        } catch let parserError as SourceParserError {
            throw SourceModuleError.parserError(parserError)
        }

        guard downloadedPackage.manifest.packageName == packageName else {
            throw SourceModuleError.updatePackageNameMismatch(
                expected: packageName,
                actual: downloadedPackage.manifest.packageName
            )
        }

        return try await store.installOrUpdate(zipData: zipData)
    }
}
