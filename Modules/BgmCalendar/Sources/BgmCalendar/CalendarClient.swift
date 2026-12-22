// BgmCalendar
// Network client for the daily broadcast endpoint (GET /calendar).

import BgmCore
import Foundation

/// Reasons a calendar request can fail.
public enum CalendarClientError: Error, Equatable, LocalizedError {
    /// The server returned an HTTP status other than 200.
    case unexpectedStatusCode(Int)
    /// The response was not an HTTP response.
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .unexpectedStatusCode(let status):
            return "每日放送请求失败（HTTP \(status)）"
        case .invalidResponse:
            return "每日放送请求返回了无效响应"
        }
    }
}

/// Client for the daily broadcast endpoint.
///
/// Usage:
/// ```swift
/// let client = CalendarClient()
/// let days = try await client.fetchCalendar()
/// ```
public struct CalendarClient: Sendable {
    /// Default server URL.
    public static let defaultBaseURL = URL(string: "https://api.bgm.tv")!

    /// Default User-Agent. The Bangumi API requires an app name and version;
    /// pass your own User-Agent with a developer identifier when distributing.
    public static let defaultUserAgent = "BgmDownloader/\(BgmCalendar.version) (m20.bgm.downloader.v5; iOS)"

    private let session: URLSession
    private let baseURL: URL
    private let userAgent: String

    public init(
        baseURL: URL = CalendarClient.defaultBaseURL,
        userAgent: String = CalendarClient.defaultUserAgent,
        session: URLSession = .shared
    ) {
        self.baseURL = baseURL
        self.userAgent = userAgent
        self.session = session
    }

    /// Fetches the daily broadcast data. The endpoint takes no parameters and
    /// requires no authentication.
    ///
    /// - Returns: Subjects grouped by weekday, usually Monday through Sunday.
    @discardableResult
    public func fetchCalendar() async throws -> [CalendarDay] {
        let endpointURL = baseURL.appendingPathComponent("calendar")
        BgmCalendar.logger.v("Fetching broadcast calendar from \(endpointURL.absoluteString)")
        var request = URLRequest(url: URLRewriteCenter.rewrite(endpointURL))
        request.httpMethod = "GET"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if !(error is CancellationError), (error as NSError).code != NSURLErrorCancelled {
                BgmCalendar.logger.e("Calendar network request failed", error: error)
            }
            throw error
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            BgmCalendar.logger.e("Calendar request returned non-HTTP response")
            throw CalendarClientError.invalidResponse
        }
        guard httpResponse.statusCode == 200 else {
            BgmCalendar.logger.e("Calendar request failed with HTTP \(httpResponse.statusCode)")
            throw CalendarClientError.unexpectedStatusCode(httpResponse.statusCode)
        }

        do {
            let days = try JSONDecoder().decode([CalendarDay].self, from: data)
            let subjectCount = days.reduce(0) { $0 + $1.items.count }
            BgmCalendar.logger.i("Fetched calendar: \(days.count) days, \(subjectCount) subjects")
            return days
        } catch {
            BgmCalendar.logger.e("Failed to decode calendar payload (\(data.count) bytes)", error: error)
            throw error
        }
    }
}
