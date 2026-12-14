import XCTest
@testable import BgmComments

final class BgmCommentsTests: XCTestCase {

    // MARK: - Parser fixtures

    /// Representative logged-out comments page: two items, dict-shaped likes for
    /// the first, list-shaped likes for the second, plus pagination and title.
    private let commentsHTML = """
    <html><body>
    <h1 class="nameSingle"><a href="/subject/622288/">FX戦士くるみちゃん</a></h1>
    <div id="comment_box" class="comment-box comment_box_lr">
      <div class="item clearit" data-item-user="905494">
        <a href="/user/905494" class="avatar">avatar</a>
        <div class="text_container text_main_even"><div class="text">
          <div class="actions_container">x</div>
          <a href="/user/905494" class="l">天镜映劫尘</a>
          <span class="starstop-s"><span class="starlight stars5"></span></span>
          <small class="grey"> 在看 </small>
          <small class="grey">@ 35m ago</small>
          <p class="comment">一整个恶心</p>
          <div class="likes_grid" id="likes_grid_53675014">
            <a class="item" data-like-related-id="53675014"><span class="emoji"></span><span class="num">4</span></a>
          </div>
        </div></div>
      </div>
      <div class="item clearit" data-item-user="xiaohftw">
        <a href="/user/xiaohftw" class="avatar">a</a>
        <a href="/user/xiaohftw" class="l">星野</a>
        <small class="grey"> 想看 </small>
        <small class="grey">@ 2026-1-20 11:25</small>
        <p class="comment">很好看<br>真的</p>
        <div class="likes_grid" id="likes_grid_53675015"><span class="num">2</span></div>
      </div>
    </div>
    <div class="page_inner"><strong class="p_cur">1</strong><a href="?page=2">2</a><span class="p_edge">( 1 / 61 )</span></div>
    <script>
    var data_likes_list = {"53675014": {"15": {"total": 4, "emoji": "15"}}, "53675015": [{"total": 2, "emoji": "6"}]};
    </script>
    </body></html>
    """

    private func fixedNow() -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(
            year: 2026, month: 1, day: 20, hour: 12, minute: 0, second: 0
        ))!
    }

    private func iso(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        formatter.timeZone = TimeZone.current
        return formatter.string(from: date)
    }

    // MARK: - Parser tests

    func testParseCommentsPage() {
        let now = fixedNow()
        let page = CommentsParser.parse(
            commentsHTML, subjectID: 622288, baseURL: "https://bgm.tv", page: 1, now: now
        )

        XCTAssertEqual(page.subjectTitle, "FX戦士くるみちゃん")
        XCTAssertEqual(page.pageInfo.page, 1)
        XCTAssertEqual(page.pageInfo.totalPages, 61)
        XCTAssertEqual(page.comments.count, 2)

        let first = page.comments[0]
        XCTAssertEqual(first.commentID, 53675014)
        XCTAssertEqual(first.subjectID, 622288)
        XCTAssertEqual(first.subjectTitle, "FX戦士くるみちゃん")
        XCTAssertEqual(first.username, "天镜映劫尘")
        XCTAssertEqual(first.userID, 905494)
        XCTAssertEqual(first.userURL, "https://bgm.tv/user/905494")
        XCTAssertEqual(first.rating, 5)
        XCTAssertEqual(first.interestStatus, "在看")
        XCTAssertEqual(first.postedAtRaw, "35m ago")
        XCTAssertEqual(first.postedAt, iso(now.addingTimeInterval(-35 * 60)))
        XCTAssertEqual(first.text, "一整个恶心")
        XCTAssertEqual(first.likes, 4)
        XCTAssertEqual(first.likeEmojis, ["15"])
        XCTAssertEqual(first.page, 1)

        let second = page.comments[1]
        XCTAssertEqual(second.commentID, 53675015)
        XCTAssertNil(second.userID) // non-numeric data-item-user
        XCTAssertEqual(second.userURL, "https://bgm.tv/user/xiaohftw")
        XCTAssertNil(second.rating)
        XCTAssertEqual(second.interestStatus, "想看")
        XCTAssertEqual(second.postedAtRaw, "2026-1-20 11:25")
        XCTAssertEqual(second.text, "很好看\n真的")
        XCTAssertEqual(second.likes, 2)
        XCTAssertEqual(second.likeEmojis, ["6"])
    }

    func testParseLikesFallsBackToVisibleNumbersWithoutJSData() {
        let html = """
        <div id="comment_box">
          <div class="item" data-item-user="7">
            <a href="/user/7" class="l">用户</a>
            <p class="comment">正文</p>
            <div class="likes_grid" id="likes_grid_42">
              <span class="num">3</span><span class="num">2</span>
            </div>
          </div>
        </div>
        """
        let comment = CommentsParser.parse(html, subjectID: 1).comments.first
        XCTAssertEqual(comment?.likes, 5)
        XCTAssertEqual(comment?.likeEmojis, [])
    }

    func testParseIgnoresNonCommentItems() {
        let html = """
        <div id="comment_box">
          <div class="item" data-item-user="7"><span>navigation</span></div>
          <div class="item" data-item-user="8">
            <a href="/user/8" class="l">用户</a>
            <p class="comment">正文</p>
            <div class="likes_grid" id="likes_grid_43"></div>
          </div>
        </div>
        """
        let page = CommentsParser.parse(html, subjectID: 1)
        XCTAssertEqual(page.comments.count, 1)
        XCTAssertEqual(page.comments.first?.username, "用户")
    }

    func testPaginationFallbackUsesLinkedPageNumbers() {
        let html = """
        <div id="comment_box"></div>
        <div class="page_inner"><a href="?page=2">2</a><a href="?page=9">9</a></div>
        """
        let info = CommentsParser.parse(html, subjectID: 1, page: 3).pageInfo
        XCTAssertEqual(info.page, 3)
        XCTAssertEqual(info.totalPages, 9)
    }

    // MARK: - Timestamp tests

    func testParseTimestampRelative() {
        let now = fixedNow()
        XCTAssertEqual(CommentsParser.parseTimestamp("6m ago", now: now), iso(now.addingTimeInterval(-360)))
        XCTAssertEqual(CommentsParser.parseTimestamp("2h 54m  ago", now: now), iso(now.addingTimeInterval(-(2 * 3600 + 54 * 60))))
        XCTAssertEqual(CommentsParser.parseTimestamp("1d 3h ago", now: now), iso(now.addingTimeInterval(-(86_400 + 3 * 3600))))
        XCTAssertEqual(CommentsParser.parseTimestamp("10s ago", now: now), iso(now.addingTimeInterval(-10)))
        XCTAssertEqual(CommentsParser.parseTimestamp("just now", now: now), iso(now))
        XCTAssertEqual(CommentsParser.parseTimestamp("刚刚", now: now), iso(now))
    }

    func testParseTimestampAbsoluteAndInvalid() {
        // Absolute timestamps are interpreted in the site's (current) time zone.
        XCTAssertEqual(
            CommentsParser.parseTimestamp("2026-1-20 11:35", now: fixedNow()),
            "2026-01-20T11:35:00"
        )
        XCTAssertNil(CommentsParser.parseTimestamp("", now: fixedNow()))
        XCTAssertNil(CommentsParser.parseTimestamp("tomorrow", now: fixedNow()))
    }

    // MARK: - Client tests

    func testCommentsURL() throws {
        let client = CommentsClient(baseURL: URL(string: "https://example.com")!)
        XCTAssertEqual(
            try client.commentsURL(subjectID: 622288).absoluteString,
            "https://example.com/subject/622288/comments"
        )
        XCTAssertEqual(
            try client.commentsURL(subjectID: 622288, page: 3).absoluteString,
            "https://example.com/subject/622288/comments?page=3"
        )
        let filtered = try client.commentsURL(subjectID: 622288, page: 2, interestType: .doings)
        XCTAssertTrue(filtered.absoluteString.contains("interest_type=doings"))
        XCTAssertTrue(filtered.absoluteString.contains("page=2"))
        XCTAssertThrowsError(try client.commentsURL(subjectID: 0)) { error in
            XCTAssertEqual(error as? CommentsError, .invalidSubjectID(0))
        }
    }

    func testFetchPageSendsHeadersAndParsesHTML() async throws {
        let session = MockURLSession { request in
            XCTAssertEqual(
                request.url?.absoluteString,
                "https://bgm.tv/subject/622288/comments"
            )
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "test-agent/1.0")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://bgm.tv/")
            return (Data(self.commentsHTML.utf8), Self.httpResponse(statusCode: 200))
        }
        let client = CommentsClient(userAgent: "test-agent/1.0", session: session)
        let page = try await client.fetchPage(subjectID: 622288, now: fixedNow())
        XCTAssertEqual(page.comments.count, 2)
        XCTAssertEqual(page.comments.first?.userURL, "https://bgm.tv/user/905494")
    }

    func testFetchPageThrowsOnHTTPError() async {
        let session = MockURLSession { _ in
            (Data(), Self.httpResponse(statusCode: 404))
        }
        let client = CommentsClient(session: session, retryCount: 1)
        do {
            _ = try await client.fetchPage(subjectID: 1)
            XCTFail("Expected an error")
        } catch let error as CommentsError {
            XCTAssertEqual(error, .unexpectedStatusCode(404))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testFetchCommentsDeduplicatesAcrossPages() async throws {
        let pageOne = """
        <div id="comment_box">
          <div class="item" data-item-user="1"><a href="/user/1" class="l">A</a><p class="comment">1</p><div class="likes_grid" id="likes_grid_10"></div></div>
          <div class="item" data-item-user="2"><a href="/user/2" class="l">B</a><p class="comment">2</p><div class="likes_grid" id="likes_grid_11"></div></div>
        </div>
        <div class="page_inner"><span class="p_edge">( 1 / 2 )</span></div>
        """
        let pageTwo = """
        <div id="comment_box">
          <div class="item" data-item-user="2"><a href="/user/2" class="l">B</a><p class="comment">2</p><div class="likes_grid" id="likes_grid_11"></div></div>
          <div class="item" data-item-user="3"><a href="/user/3" class="l">C</a><p class="comment">3</p><div class="likes_grid" id="likes_grid_12"></div></div>
        </div>
        <div class="page_inner"><span class="p_edge">( 2 / 2 )</span></div>
        """
        let session = MockURLSession { request in
            let html = request.url?.query?.contains("page=2") == true ? pageTwo : pageOne
            return (Data(html.utf8), Self.httpResponse(statusCode: 200))
        }
        let page = try await CommentsClient(session: session).fetchComments(subjectID: 1)
        XCTAssertEqual(page.comments.map(\.commentID), [10, 11, 12])
        XCTAssertEqual(page.pageInfo.totalPages, 2)
    }

    private static func httpResponse(statusCode: Int) -> HTTPURLResponse {
        HTTPURLResponse(
            url: URL(string: "https://bgm.tv/subject/1/comments")!,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: nil
        )!
    }
}

/// A mock URLSession for verifying request construction and client behavior.
private final class MockURLSession: URLSession, @unchecked Sendable {
    private let handler: (URLRequest) throws -> (Data, URLResponse)

    init(handler: @escaping (URLRequest) throws -> (Data, URLResponse)) {
        self.handler = handler
        super.init()
    }

    override func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try handler(request)
    }
}
