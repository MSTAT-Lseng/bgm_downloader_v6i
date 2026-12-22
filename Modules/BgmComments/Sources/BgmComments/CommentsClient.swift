// BgmComments
// Async network client that fetches and parses Bangumi subject comments pages.

import BgmCore
import Foundation

/// Fetches 吐槽 (short comments) from the Bangumi subject comments HTML page.
///
/// The Bangumi API endpoints for comments return 404, so this client scrapes
/// `https://bgm.tv/subject/{id}/comments` and parses it with `CommentsParser`.
public struct CommentsClient: Sendable {
    /// Default site root.
    public static let defaultBaseURL = URL(string: "https://bgm.tv")!

    /// Default User-Agent matching the app's other network clients.
    public static let defaultUserAgent = "BgmDownloader/\(BgmComments.version) (m20.bgm.downloader.v5; iOS)"

    private let baseURL: URL
    private let userAgent: String
    private let session: URLSession
    private let retryCount: Int
    private let requestDelay: TimeInterval

    public init(
        baseURL: URL = CommentsClient.defaultBaseURL,
        userAgent: String = CommentsClient.defaultUserAgent,
        session: URLSession = .shared,
        retryCount: Int = 3,
        requestDelay: TimeInterval = 0
    ) {
        self.baseURL = baseURL
        self.userAgent = userAgent
        self.session = session
        self.retryCount = max(1, retryCount)
        self.requestDelay = max(0, requestDelay)
    }

    /// Builds the comments page URL for a subject.
    public func commentsURL(
        subjectID: Int,
        page: Int = 1,
        interestType: CommentInterestType = .all
    ) throws -> URL {
        guard subjectID >= 1 else {
            throw CommentsError.invalidSubjectID(subjectID)
        }
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent("subject/\(subjectID)/comments"),
            resolvingAgainstBaseURL: false
        ) else {
            throw CommentsError.invalidURL
        }
        var items: [URLQueryItem] = []
        if page > 1 {
            items.append(URLQueryItem(name: "page", value: String(page)))
        }
        if interestType != .all {
            items.append(URLQueryItem(name: "interest_type", value: interestType.rawValue))
        }
        if !items.isEmpty {
            components.queryItems = items
        }
        guard let url = components.url else {
            throw CommentsError.invalidURL
        }
        return url
    }

    /// Fetches a single comments page and parses it.
    @discardableResult
    public func fetchPage(
        subjectID: Int,
        page: Int = 1,
        interestType: CommentInterestType = .all,
        now: Date = Date()
    ) async throws -> CommentPage {
        guard subjectID >= 1 else {
            throw CommentsError.invalidSubjectID(subjectID)
        }
        let url = try commentsURL(subjectID: subjectID, page: page, interestType: interestType)
        BgmComments.logger.v("Fetching comments page \(page) for subject \(subjectID) (filter=\(interestType.rawValue))")
        let html = try await fetchHTML(url: url)
        let parsed = CommentsParser.parse(
            html,
            subjectID: subjectID,
            baseURL: baseURL.absoluteString,
            page: page,
            now: now
        )
        BgmComments.logger.i(
            "Loaded comments for subject \(subjectID) page \(parsed.pageInfo.page)/\(parsed.pageInfo.totalPages): \(parsed.comments.count) items"
        )
        return parsed
    }

    /// Fetches comments across pages, deduplicating by comment ID.
    ///
    /// - Parameters:
    ///   - subjectID: Bangumi subject ID (must be at least 1).
    ///   - interestType: Optional interest status filter.
    ///   - startPage: First page to fetch (defaults to 1).
    ///   - maxPages: Maximum number of pages to fetch. `nil` means all pages.
    ///   - maxComments: Maximum number of comments to collect. `nil` means no limit.
    /// - Returns: All collected comments plus the last page's pagination info and subject title.
    @discardableResult
    public func fetchComments(
        subjectID: Int,
        interestType: CommentInterestType = .all,
        startPage: Int = 1,
        maxPages: Int? = nil,
        maxComments: Int? = nil,
        now: Date = Date()
    ) async throws -> CommentPage {
        guard subjectID >= 1 else {
            throw CommentsError.invalidSubjectID(subjectID)
        }
        guard startPage >= 1 else {
            throw CommentsError.invalidSubjectID(startPage)
        }

        var collected: [BangumiComment] = []
        var seenIDs = Set<Int>()
        var subjectTitle = ""
        var pageInfo = CommentPageInfo(page: startPage, totalPages: 1)
        var page = startPage
        var fetchedPages = 0

        while true {
            if let limit = maxComments, collected.count >= limit { break }
            if let limit = maxPages, fetchedPages >= limit { break }

            let result = try await fetchPage(
                subjectID: subjectID,
                page: page,
                interestType: interestType,
                now: now
            )
            if subjectTitle.isEmpty { subjectTitle = result.subjectTitle }
            pageInfo = result.pageInfo

            for comment in result.comments {
                if let limit = maxComments, collected.count >= limit { break }
                if let id = comment.commentID {
                    if seenIDs.contains(id) { continue }
                    seenIDs.insert(id)
                }
                collected.append(comment)
            }

            fetchedPages += 1
            if page >= pageInfo.totalPages { break }
            page += 1

            if requestDelay > 0 {
                let nanos = UInt64(requestDelay * 1_000_000_000)
                try await Task.sleep(nanoseconds: nanos)
            }
        }

        return CommentPage(subjectTitle: subjectTitle, comments: collected, pageInfo: pageInfo)
    }

    // MARK: - Private

    private func fetchHTML(url: URL) async throws -> String {
        var request = URLRequest(url: URLRewriteCenter.rewrite(url))
        request.httpMethod = "GET"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://bgm.tv/", forHTTPHeaderField: "Referer")
        request.setValue("text/html; charset=utf-8", forHTTPHeaderField: "Accept")

        var lastError: Error?
        for attempt in 1...retryCount {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw CommentsError.requestFailed("无效响应")
                }
                guard (200...299).contains(http.statusCode) else {
                    throw CommentsError.unexpectedStatusCode(http.statusCode)
                }
                guard let html = String(data: data, encoding: .utf8) else {
                    throw CommentsError.parseFailed("响应不是有效的 UTF-8 文本")
                }
                return html
            } catch {
                if error is CancellationError || (error as NSError).code == NSURLErrorCancelled {
                    throw error
                }
                lastError = error
                if attempt < retryCount {
                    BgmComments.logger.w(
                        "Comments request attempt \(attempt)/\(retryCount) failed for \(url.absoluteString)",
                        error: error
                    )
                } else {
                    BgmComments.logger.e(
                        "Comments request failed after \(retryCount) attempts for \(url.absoluteString)",
                        error: error
                    )
                }
            }
        }
        if let commentsError = lastError as? CommentsError {
            throw commentsError
        }
        throw CommentsError.requestFailed(lastError?.localizedDescription ?? "未知错误")
    }
}
