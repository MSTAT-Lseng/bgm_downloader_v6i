// BgmSubjectDetail
// Network client for GET /v0/subjects/{subject_id} and GET /v0/episodes.

import BgmCore
import Foundation

/// Reasons a subject detail request can fail.
public enum SubjectDetailClientError: Error, Equatable, LocalizedError {
    /// The server returned an HTTP status other than 200.
    case unexpectedStatusCode(Int)
    /// The response was not an HTTP response.
    case invalidResponse
    /// The subject ID was less than 1.
    case invalidSubjectID(Int)
    /// The episode page size was outside 1...200.
    case invalidLimit(Int)
    /// The episode page offset was negative.
    case invalidOffset(Int)
    /// The request URL could not be constructed.
    case invalidRequestURL
    /// The API returned a structured 400/404 error body.
    case apiError(statusCode: Int, error: SubjectDetailAPIError)

    public var errorDescription: String? {
        switch self {
        case .unexpectedStatusCode(let status):
            return "番剧详情请求失败（HTTP \(status)）"
        case .invalidResponse:
            return "番剧详情请求返回了无效响应"
        case .invalidSubjectID(let id):
            return "无效的条目 ID：\(id)"
        case .invalidLimit(let limit):
            return "无效的分页大小：\(limit)（须为 1–200）"
        case .invalidOffset(let offset):
            return "无效的分页偏移：\(offset)"
        case .invalidRequestURL:
            return "无法构造请求地址"
        case .apiError(let statusCode, let error):
            return "番剧详情请求失败（HTTP \(statusCode)）：\(error.description)"
        }
    }
}

/// Error body returned by the API for 400/404 responses (schema `ErrorDetail`).
public struct SubjectDetailAPIError: Codable, Equatable, Sendable {
    public let title: String
    public let description: String
    /// Either a plain string or an object with `error` and `path` fields.
    public let details: SubjectDetailAPIErrorDetails?

    public init(title: String, description: String, details: SubjectDetailAPIErrorDetails?) {
        self.title = title
        self.description = description
        self.details = details
    }
}

/// The `details` field of an API error response.
public enum SubjectDetailAPIErrorDetails: Codable, Equatable, Sendable {
    case message(String)
    case object(error: String?, path: String?)

    private struct ObjectValue: Codable {
        let error: String?
        let path: String?
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let message = try? container.decode(String.self) {
            self = .message(message)
        } else if let object = try? container.decode(ObjectValue.self) {
            self = .object(error: object.error, path: object.path)
        } else {
            throw DecodingError.typeMismatch(
                SubjectDetailAPIErrorDetails.self,
                .init(
                    codingPath: container.codingPath,
                    debugDescription: "Expected a string or an error object"
                )
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .message(let message): try container.encode(message)
        case .object(let error, let path):
            try container.encode(ObjectValue(error: error, path: path))
        }
    }
}

/// Client for the Bangumi subject detail and episode endpoints.
///
/// Usage:
/// ```swift
/// let client = SubjectDetailClient()
/// let subject = try await client.fetchSubject(id: 12)
/// let episodes = try await client.fetchEpisodes(subjectID: 12)
/// ```
public struct SubjectDetailClient: Sendable {
    /// Default server URL.
    public static let defaultBaseURL = URL(string: "https://api.bgm.tv")!

    /// Default User-Agent. The Bangumi API requires an app name and version;
    /// pass your own User-Agent with a developer identifier when distributing.
    public static let defaultUserAgent = "BgmDownloader/\(BgmSubjectDetail.version) (m20.bgm.downloader.v5; iOS)"

    private let session: URLSession
    private let baseURL: URL
    private let userAgent: String
    private let accessToken: String?

    public init(
        baseURL: URL = SubjectDetailClient.defaultBaseURL,
        userAgent: String = SubjectDetailClient.defaultUserAgent,
        accessToken: String? = nil,
        session: URLSession = .shared
    ) {
        self.baseURL = baseURL
        self.userAgent = userAgent
        self.accessToken = accessToken
        self.session = session
    }

    /// Fetches full details for a subject.
    ///
    /// - Parameter id: Bangumi subject ID (must be at least 1).
    /// - Returns: The decoded subject detail.
    /// - Throws: `SubjectDetailClientError` for transport, HTTP and decoding failures.
    @discardableResult
    public func fetchSubject(id: Int) async throws -> SubjectDetail {
        guard id >= 1 else {
            throw SubjectDetailClientError.invalidSubjectID(id)
        }

        let endpointURL = baseURL.appendingPathComponent("v0/subjects/\(id)")
        BgmSubjectDetail.logger.v("Fetching subject detail \(id) from \(endpointURL.absoluteString)")
        var request = URLRequest(url: URLRewriteCenter.rewrite(endpointURL))
        request.httpMethod = "GET"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let accessToken, !accessToken.isEmpty {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if !(error is CancellationError), (error as NSError).code != NSURLErrorCancelled {
                BgmSubjectDetail.logger.e("Subject \(id) detail network request failed", error: error)
            }
            throw error
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            BgmSubjectDetail.logger.e("Subject \(id) detail request returned non-HTTP response")
            throw SubjectDetailClientError.invalidResponse
        }
        guard httpResponse.statusCode == 200 else {
            // Best-effort: attach the API's error body when it is decodable.
            if (httpResponse.statusCode == 400 || httpResponse.statusCode == 404),
               let apiError = try? JSONDecoder().decode(SubjectDetailAPIError.self, from: data) {
                BgmSubjectDetail.logger.e("Subject \(id) detail API error HTTP \(httpResponse.statusCode): \(apiError.description)")
                throw SubjectDetailClientError.apiError(statusCode: httpResponse.statusCode, error: apiError)
            }
            BgmSubjectDetail.logger.e("Subject \(id) detail request failed with HTTP \(httpResponse.statusCode)")
            throw SubjectDetailClientError.unexpectedStatusCode(httpResponse.statusCode)
        }

        do {
            let detail = try JSONDecoder().decode(SubjectDetail.self, from: data)
            BgmSubjectDetail.logger.i("Fetched subject detail \(id): \(detail.displayTitle)")
            return detail
        } catch {
            BgmSubjectDetail.logger.e("Failed to decode subject \(id) detail (\(data.count) bytes)", error: error)
            throw error
        }
    }

    // MARK: - Episodes (GET /v0/episodes)

    /// Fetches a paginated chapter list for a subject.
    ///
    /// - Parameters:
    ///   - subjectID: Bangumi subject ID (must be at least 1). Sent as the required `subject_id` query parameter.
    ///   - type: Optional chapter type filter (`0` main story, `1` SP, `2` OP, `3` ED, `4` preview, `5` MAD, `6` other).
    ///   - limit: Page size, 1...200 (API default 100).
    ///   - offset: Pagination offset, >= 0 (API default 0).
    /// - Returns: The decoded paginated episode list.
    /// - Throws: `SubjectDetailClientError` for invalid parameters, transport, HTTP and decoding failures.
    @discardableResult
    public func fetchEpisodes(
        subjectID: Int,
        type: Int? = nil,
        limit: Int = 100,
        offset: Int = 0
    ) async throws -> SubjectEpisodePage {
        guard subjectID >= 1 else {
            throw SubjectDetailClientError.invalidSubjectID(subjectID)
        }
        guard (1...200).contains(limit) else {
            throw SubjectDetailClientError.invalidLimit(limit)
        }
        guard offset >= 0 else {
            throw SubjectDetailClientError.invalidOffset(offset)
        }

        guard var components = URLComponents(
            url: baseURL.appendingPathComponent("v0/episodes"), resolvingAgainstBaseURL: false
        ) else {
            throw SubjectDetailClientError.invalidRequestURL
        }
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "subject_id", value: String(subjectID)),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset))
        ]
        if let type {
            queryItems.append(URLQueryItem(name: "type", value: String(type)))
        }
        components.queryItems = queryItems
        guard let url = components.url else {
            throw SubjectDetailClientError.invalidRequestURL
        }

        BgmSubjectDetail.logger.v("Fetching episodes for subject \(subjectID) (offset=\(offset), limit=\(limit))")
        var request = URLRequest(url: URLRewriteCenter.rewrite(url))
        request.httpMethod = "GET"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let accessToken, !accessToken.isEmpty {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if !(error is CancellationError), (error as NSError).code != NSURLErrorCancelled {
                BgmSubjectDetail.logger.e("Episodes request failed for subject \(subjectID)", error: error)
            }
            throw error
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            BgmSubjectDetail.logger.e("Episodes request returned non-HTTP response for subject \(subjectID)")
            throw SubjectDetailClientError.invalidResponse
        }
        guard httpResponse.statusCode == 200 else {
            if (httpResponse.statusCode == 400 || httpResponse.statusCode == 404),
               let apiError = try? JSONDecoder().decode(SubjectDetailAPIError.self, from: data) {
                BgmSubjectDetail.logger.e("Episodes API error HTTP \(httpResponse.statusCode) for subject \(subjectID): \(apiError.description)")
                throw SubjectDetailClientError.apiError(statusCode: httpResponse.statusCode, error: apiError)
            }
            BgmSubjectDetail.logger.e("Episodes request failed with HTTP \(httpResponse.statusCode) for subject \(subjectID)")
            throw SubjectDetailClientError.unexpectedStatusCode(httpResponse.statusCode)
        }

        do {
            let page = try JSONDecoder().decode(SubjectEpisodePage.self, from: data)
            BgmSubjectDetail.logger.i("Fetched \(page.data.count)/\(page.total) episodes for subject \(subjectID) (offset=\(offset))")
            return page
        } catch {
            BgmSubjectDetail.logger.e("Failed to decode episodes for subject \(subjectID)", error: error)
            throw error
        }
    }
}
