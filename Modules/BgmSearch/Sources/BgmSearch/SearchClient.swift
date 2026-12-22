// BgmSearch
// Network client for the subject search endpoint (POST /v0/search/subjects).

import BgmCore
import Foundation

/// Reasons a search request can fail.
public enum SearchClientError: Error, Equatable, LocalizedError {
    /// The keyword was empty after trimming whitespace.
    case emptyKeyword
    /// The server returned an HTTP status other than 200.
    case unexpectedStatusCode(Int)
    /// The response was not an HTTP response.
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .emptyKeyword:
            return "请输入要搜索的番剧名称"
        case .unexpectedStatusCode(let status):
            return "番剧搜索请求失败（HTTP \(status)）"
        case .invalidResponse:
            return "番剧搜索请求返回了无效响应"
        }
    }
}

/// Client for the subject search endpoint.
///
/// Usage:
/// ```swift
/// let client = SearchClient()
/// let page = try await client.searchSubjects(keyword: "葬送的芙莉莲")
/// ```
public struct SearchClient: Sendable {
    /// Default server URL.
    public static let defaultBaseURL = URL(string: "https://api.bgm.tv")!

    /// Default User-Agent. The Bangumi API requires an app name and version;
    /// pass your own User-Agent with a developer identifier when distributing.
    public static let defaultUserAgent = "BgmDownloader/\(BgmSearch.version) (m20.bgm.downloader.v5; iOS)"

    /// Default page size.
    public static let defaultLimit = 20

    /// Subject type used for anime (`2`).
    public static let animeSubjectType = 2

    private let session: URLSession
    private let baseURL: URL
    private let userAgent: String
    private let limit: Int

    public init(
        baseURL: URL = SearchClient.defaultBaseURL,
        userAgent: String = SearchClient.defaultUserAgent,
        session: URLSession = .shared,
        limit: Int = SearchClient.defaultLimit
    ) {
        self.baseURL = baseURL
        self.userAgent = userAgent
        self.session = session
        self.limit = max(1, limit)
    }

    /// Searches anime subjects by keyword.
    ///
    /// The endpoint takes `limit` and `offset` as query parameters; a `filter` object in
    /// the JSON body restricts the subject type. A keyword without matches returns an
    /// empty `data` array with HTTP 200.
    ///
    /// - Parameters:
    ///   - keyword: Title to search for; surrounding whitespace is trimmed.
    ///   - offset: Number of leading results to skip; `0` returns the first page.
    /// - Returns: One page of matching anime subjects.
    @discardableResult
    public func searchSubjects(keyword: String, offset: Int = 0) async throws -> SearchSubjectPage {
        let trimmedKeyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKeyword.isEmpty else {
            throw SearchClientError.emptyKeyword
        }
        let safeOffset = max(0, offset)

        let endpointURL = baseURL.appendingPathComponent("v0/search/subjects")
        guard var components = URLComponents(url: endpointURL, resolvingAgainstBaseURL: false) else {
            throw SearchClientError.invalidResponse
        }
        components.queryItems = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(safeOffset)),
        ]
        guard let requestURL = components.url else {
            throw SearchClientError.invalidResponse
        }

        BgmSearch.logger.v(
            "Searching subjects for keyword \"\(trimmedKeyword)\" (offset=\(safeOffset)) at \(requestURL.absoluteString)"
        )
        var request = URLRequest(url: URLRewriteCenter.rewrite(requestURL))
        request.httpMethod = "POST"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            request.httpBody = try JSONEncoder().encode(
                SearchRequestBody(
                    keyword: trimmedKeyword,
                    filter: SearchRequestFilter(type: [Self.animeSubjectType])
                )
            )
        } catch {
            BgmSearch.logger.e("Failed to encode search request body", error: error)
            throw error
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if !(error is CancellationError), (error as NSError).code != NSURLErrorCancelled {
                BgmSearch.logger.e("Search network request failed", error: error)
            }
            throw error
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            BgmSearch.logger.e("Search request returned non-HTTP response")
            throw SearchClientError.invalidResponse
        }
        guard httpResponse.statusCode == 200 else {
            BgmSearch.logger.e("Search request failed with HTTP \(httpResponse.statusCode)")
            throw SearchClientError.unexpectedStatusCode(httpResponse.statusCode)
        }

        do {
            let page = try JSONDecoder().decode(SearchSubjectPage.self, from: data)
            BgmSearch.logger.i(
                "Search for \"\(trimmedKeyword)\" (offset=\(safeOffset)) returned \(page.data.count) of \(page.total) subjects"
            )
            return page
        } catch {
            BgmSearch.logger.e("Failed to decode search payload (\(data.count) bytes)", error: error)
            throw error
        }
    }
}

/// JSON body of `POST /v0/search/subjects`.
private struct SearchRequestBody: Encodable {
    let keyword: String
    let filter: SearchRequestFilter
}

/// `filter` object of the search request body.
private struct SearchRequestFilter: Encodable {
    let type: [Int]
}
