import XCTest
@testable import BgmSubjectDetail

final class BgmSubjectDetailTests: XCTestCase {

    /// A representative response with all fields, flexible infobox values and tags.
    private let subjectJSON = """
    {
      "id": 12,
      "type": 2,
      "name": "ちょびっツ",
      "name_cn": "人形电脑天使心",
      "summary": "简介",
      "series": false,
      "nsfw": false,
      "locked": false,
      "date": "2002-04-02",
      "platform": "TV",
      "images": {
        "large": "http://lain.bgm.tv/pic/cover/l/1.jpg",
        "common": "http://lain.bgm.tv/pic/cover/c/1.jpg",
        "medium": "http://lain.bgm.tv/pic/cover/m/1.jpg",
        "small": "http://lain.bgm.tv/pic/cover/s/1.jpg",
        "grid": "http://lain.bgm.tv/pic/cover/g/1.jpg"
      },
      "infobox": [
        { "key": "话数", "value": "27" },
        { "key": "别名", "value": [{ "v": "Chobits" }] },
        { "key": "其他别名", "value": [{ "k": "英文名", "v": "Chobits" }] }
      ],
      "volumes": 0,
      "eps": 27,
      "total_episodes": 27,
      "rating": {
        "rank": 953,
        "total": 5608,
        "count": { "10": 265, "9": 544, "1": 6 },
        "score": 7.5
      },
      "collection": {
        "wish": 4426, "collect": 9140, "doing": 986,
        "on_hold": 1089, "dropped": 290
      },
      "meta_tags": ["科幻", "TV", "恋爱"],
      "tags": [
        { "name": "CLAMP", "count": 1354, "total_count": 18168 }
      ]
    }
    """

    func testDecodeSubject() throws {
        let subject = try JSONDecoder().decode(SubjectDetail.self, from: Data(subjectJSON.utf8))

        XCTAssertEqual(subject.id, 12)
        XCTAssertEqual(subject.type, 2)
        XCTAssertEqual(subject.subjectType, .anime)
        XCTAssertEqual(subject.displayTitle, "人形电脑天使心")
        XCTAssertEqual(subject.date, "2002-04-02")
        XCTAssertEqual(subject.platform, "TV")
        XCTAssertEqual(subject.images.large, "http://lain.bgm.tv/pic/cover/l/1.jpg")
        XCTAssertEqual(subject.preferredCoverURL?.absoluteString, "https://lain.bgm.tv/pic/cover/l/1.jpg")
        XCTAssertEqual(subject.eps, 27)
        XCTAssertEqual(subject.totalEpisodes, 27)
        XCTAssertEqual(subject.rating.score, 7.5)
        XCTAssertEqual(subject.rating.rank, 953)
        XCTAssertEqual(subject.rating.count["10"], 265)
        XCTAssertEqual(subject.collection.onHold, 1089)
        XCTAssertEqual(subject.metaTags, ["科幻", "TV", "恋爱"])
        XCTAssertEqual(subject.tags.first?.totalCount, 18168)

        XCTAssertEqual(subject.infoboxByKey["话数"], .string("27"))
        XCTAssertEqual(
            subject.infoboxByKey["别名"],
            .values([SubjectInfoboxValueItem(value: "Chobits")])
        )
        XCTAssertEqual(
            subject.infoboxByKey["其他别名"],
            .keyValues([SubjectInfoboxKeyValue(key: "英文名", value: "Chobits")])
        )
    }

    func testClientSendsGetRequestWithUserAgentAndToken() async throws {
        let session = MockURLSession { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.bgm.tv/v0/subjects/12")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "test-agent/1.0")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
            return (Data(self.subjectJSON.utf8), Self.httpResponse(statusCode: 200))
        }

        let subject = try await SubjectDetailClient(
            userAgent: "test-agent/1.0",
            accessToken: "test-token",
            session: session
        ).fetchSubject(id: 12)
        XCTAssertEqual(subject.id, 12)
    }

    func testClientOmitsAuthorizationWithoutToken() async throws {
        let session = MockURLSession { request in
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return (Data(self.subjectJSON.utf8), Self.httpResponse(statusCode: 200))
        }

        _ = try await SubjectDetailClient(userAgent: "test-agent/1.0", session: session)
            .fetchSubject(id: 12)
    }

    func testClientParsesAPIErrorBody() async throws {
        let errorJSON = """
        { "title": "Not Found", "description": "Subject not found",
          "details": { "error": "subject_not_found", "path": "/v0/subjects/999999" } }
        """
        let session = MockURLSession { _ in
            (Data(errorJSON.utf8), Self.httpResponse(statusCode: 404))
        }

        do {
            _ = try await SubjectDetailClient(session: session).fetchSubject(id: 999999)
            XCTFail("Expected an error to be thrown")
        } catch let error as SubjectDetailClientError {
            guard case .apiError(let statusCode, let apiError) = error else {
                return XCTFail("Expected .apiError, got \(error)")
            }
            XCTAssertEqual(statusCode, 404)
            XCTAssertEqual(apiError.title, "Not Found")
            XCTAssertEqual(apiError.details, .object(
                error: "subject_not_found",
                path: "/v0/subjects/999999"
            ))
        }
    }

    func testClientRejectsInvalidSubjectID() async throws {
        let session = MockURLSession { _ in
            XCTFail("The session should not be called")
            return (Data(), Self.httpResponse(statusCode: 200))
        }

        do {
            _ = try await SubjectDetailClient(session: session).fetchSubject(id: 0)
            XCTFail("Expected an error to be thrown")
        } catch let error as SubjectDetailClientError {
            XCTAssertEqual(error, .invalidSubjectID(0))
        }
    }

    private static func httpResponse(statusCode: Int) -> HTTPURLResponse {
        HTTPURLResponse(
            url: URL(string: "https://api.bgm.tv/v0/subjects/12")!,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: nil
        )!
    }
}

/// A mock URLSession for verifying request construction and error handling.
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
