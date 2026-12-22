// BgmOnboarding
// Network client for fetching the remote preset source module catalog.

import BgmCore
import Foundation

/// Fetches `preset_list.json` from the remote recommended modules repository.
public struct PresetModuleClient: Sendable {
    public static let defaultCatalogURL = URL(
        string: "https://raw.githubusercontent.com/MSTAT-Lseng/bgm_downloader_modules/master/preset_list.json"
    )!

    public typealias DataFetcher = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    public let catalogURL: URL
    public let userAgent: String
    private let fetcher: DataFetcher

    public init(
        catalogURL: URL = defaultCatalogURL,
        session: URLSession = .shared,
        userAgent: String = "BgmDownloader/6.0.1 (m20.bgm.downloader.v5; iOS)"
    ) {
        self.catalogURL = catalogURL
        self.userAgent = userAgent
        self.fetcher = { request in
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw PresetModuleError.invalidResponse
            }
            return (data, http)
        }
    }

    public init(
        catalogURL: URL = defaultCatalogURL,
        userAgent: String = "BgmDownloader/6.0.1 (m20.bgm.downloader.v5; iOS)",
        fetcher: @escaping DataFetcher
    ) {
        self.catalogURL = catalogURL
        self.userAgent = userAgent
        self.fetcher = fetcher
    }

    /// Downloads and decodes the recommended module catalog.
    public func fetchCatalog() async throws -> PresetModuleCatalog {
        let rewrittenURL = URLRewriteCenter.rewrite(catalogURL)
        BgmOnboarding.logger.i("Fetching preset module catalog from \(rewrittenURL.absoluteString)")

        var request = URLRequest(
            url: rewrittenURL,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 20
        )
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await fetcher(request)
        } catch let error as PresetModuleError {
            BgmOnboarding.logger.e("Failed to fetch preset module catalog", error: error)
            throw error
        } catch {
            BgmOnboarding.logger.e("Network error fetching preset module catalog", error: error)
            throw PresetModuleError.networkFailure(error.localizedDescription)
        }

        guard (200..<300).contains(response.statusCode) else {
            BgmOnboarding.logger.e("Preset module catalog request returned HTTP \(response.statusCode)")
            throw PresetModuleError.httpStatus(response.statusCode)
        }

        do {
            let catalog = try JSONDecoder().decode(PresetModuleCatalog.self, from: data)
            BgmOnboarding.logger.v(
                "Loaded preset catalog: \(catalog.stable.count) stable, \(catalog.beta.count) beta modules"
            )
            return catalog
        } catch {
            BgmOnboarding.logger.e("Failed to decode preset module catalog", error: error)
            throw PresetModuleError.decodingFailed(error.localizedDescription)
        }
    }
}
