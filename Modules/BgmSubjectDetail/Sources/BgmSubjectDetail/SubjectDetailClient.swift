// BgmSubjectDetail
// Network client for the subject detail endpoint (GET /v0/subjects/{subject_id}).

import Foundation

/// Reasons a subject detail request can fail.
public enum SubjectDetailClientError: Error, Equatable, LocalizedError {
    /// The server returned an HTTP status other than 200.
    case unexpectedStatusCode(Int)
    /// The response was not an HTTP response.
    case invalidResponse
    /// The subject ID was less than 1.
    case invalidSubjectID(Int)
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

/// Client for the subject detail endpoint.
///
/// Usage:
/// ```swift
/// let client = SubjectDetailClient()
/// let subject = try await client.fetchSubject(id: 12)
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

        var request = URLRequest(
            url: baseURL.appendingPathComponent("v0/subjects/\(id)")
        )
        request.httpMethod = "GET"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let accessToken, !accessToken.isEmpty {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw SubjectDetailClientError.invalidResponse
        }
        guard httpResponse.statusCode == 200 else {
            // Best-effort: attach the API's error body when it is decodable.
            if (httpResponse.statusCode == 400 || httpResponse.statusCode == 404),
               let apiError = try? JSONDecoder().decode(SubjectDetailAPIError.self, from: data) {
                throw SubjectDetailClientError.apiError(statusCode: httpResponse.statusCode, error: apiError)
            }
            throw SubjectDetailClientError.unexpectedStatusCode(httpResponse.statusCode)
        }

        return try JSONDecoder().decode(SubjectDetail.self, from: data)
    }
}
