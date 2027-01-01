// BgmSubjectDetail
// Network client for Bangumi subject details, characters and episodes.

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

/// Client for the Bangumi subject detail, character and episode endpoints.
///
/// Usage:
/// ```swift
/// let client = SubjectDetailClient()
/// let subject = try await client.fetchSubject(id: 12)
/// let characters = try await client.fetchCharacters(subjectID: 12)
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
    /// - Throws: `SubjectDetailClientError` for invalid IDs or responses, or the underlying transport or decoding error.
    @discardableResult
    public func fetchSubject(id: Int) async throws -> SubjectDetail {
        guard id >= 1 else {
            throw SubjectDetailClientError.invalidSubjectID(id)
        }

        let endpointURL = baseURL.appendingPathComponent("v0/subjects/\(id)")
        BgmSubjectDetail.logger.v("Fetching subject detail \(id) from \(endpointURL.absoluteString)")
        let detail: SubjectDetail = try await get(endpointURL, context: "Subject \(id) detail")
        BgmSubjectDetail.logger.i("Fetched subject detail \(id): \(detail.displayTitle)")
        return detail
    }

    // MARK: - Characters (GET /v0/subjects/{subject_id}/characters)

    /// Fetches all characters and their credited actors in the order returned by Bangumi.
    ///
    /// - Parameter subjectID: Bangumi subject ID (must be at least 1).
    /// - Throws: `SubjectDetailClientError` for invalid IDs or responses, or the underlying transport or decoding error.
    @discardableResult
    public func fetchCharacters(subjectID: Int) async throws -> [SubjectCharacter] {
        guard subjectID >= 1 else {
            throw SubjectDetailClientError.invalidSubjectID(subjectID)
        }

        let url = baseURL.appendingPathComponent("v0/subjects/\(subjectID)/characters")
        BgmSubjectDetail.logger.v("Fetching characters for subject \(subjectID)")
        let characters: [SubjectCharacter] = try await get(url, context: "Characters for subject \(subjectID)")
        BgmSubjectDetail.logger.i("Fetched \(characters.count) characters for subject \(subjectID)")
        return characters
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
    /// - Throws: `SubjectDetailClientError` for invalid parameters or responses, or the underlying transport or decoding error.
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
        let page: SubjectEpisodePage = try await get(url, context: "Episodes for subject \(subjectID)")
        BgmSubjectDetail.logger.i("Fetched \(page.data.count)/\(page.total) episodes for subject \(subjectID) (offset=\(offset))")
        return page
    }

    // MARK: - Shared request handling

    private func get<Response: Decodable>(_ endpointURL: URL, context: String) async throws -> Response {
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
                BgmSubjectDetail.logger.e("\(context) network request failed", error: error)
            }
            throw error
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            BgmSubjectDetail.logger.e("\(context) request returned non-HTTP response")
            throw SubjectDetailClientError.invalidResponse
        }
        guard httpResponse.statusCode == 200 else {
            // Best-effort: attach the API's error body when it is decodable.
            if (httpResponse.statusCode == 400 || httpResponse.statusCode == 404),
               let apiError = try? JSONDecoder().decode(SubjectDetailAPIError.self, from: data) {
                BgmSubjectDetail.logger.e("\(context) API error HTTP \(httpResponse.statusCode): \(apiError.description)")
                throw SubjectDetailClientError.apiError(statusCode: httpResponse.statusCode, error: apiError)
            }
            BgmSubjectDetail.logger.e("\(context) request failed with HTTP \(httpResponse.statusCode)")
            throw SubjectDetailClientError.unexpectedStatusCode(httpResponse.statusCode)
        }

        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            BgmSubjectDetail.logger.e("Failed to decode \(context) (\(data.count) bytes)", error: error)
            throw error
        }
    }
}
