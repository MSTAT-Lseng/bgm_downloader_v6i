import XCTest
@testable import BgmCalendar

final class BgmCalendarTests: XCTestCase {

    /// A representative response with full fields, a null cover and partial collection fields.
    private let calendarJSON = """
    [
      {
        "weekday": { "en": "Mon", "cn": "星期一", "ja": "月耀日", "id": 1 },
        "items": [
          {
            "id": 12,
            "url": "https://bgm.tv/subject/12",
            "type": 2,
            "name": "ちょびっツ",
            "name_cn": "人形电脑天使心",
            "summary": "简介",
            "air_date": "2002-04-02",
            "air_weekday": 1,
            "eps": 27,
            "eps_count": 27,
            "rating": {
              "total": 2289,
              "count": { "10": 130, "9": 284, "1": 5 },
              "score": 7.6
            },
            "rank": 573,
            "collection": {
              "wish": 608, "collect": 3010, "doing": 103,
              "on_hold": 284, "dropped": 86
            },
            "images": {
              "large": "https://lain.bgm.tv/pic/cover/l/c2/0a/12_24O6L.jpg",
              "common": "https://lain.bgm.tv/pic/cover/c/c2/0a/12_24O6L.jpg",
              "medium": "https://lain.bgm.tv/pic/cover/m/c2/0a/12_24O6L.jpg",
              "small": "https://lain.bgm.tv/pic/cover/s/c2/0a/12_24O6L.jpg",
              "grid": "https://lain.bgm.tv/pic/cover/g/c2/0a/12_24O6L.jpg"
            }
          },
          {
            "id": 13,
            "url": "https://bgm.tv/subject/13",
            "type": 2,
            "name": "No Cover",
            "name_cn": "",
            "summary": "",
            "air_date": "2002-04-09",
            "air_weekday": 1,
            "images": null,
            "collection": { "doing": 1 }
          }
        ]
      }
    ]
    """

    func testDecodeCalendar() throws {
        let days = try JSONDecoder().decode([CalendarDay].self, from: Data(calendarJSON.utf8))

        XCTAssertEqual(days.count, 1)
        let day = try XCTUnwrap(days.first)
        XCTAssertEqual(day.weekday.en, "Mon")
        XCTAssertEqual(day.weekday.cn, "星期一")
        XCTAssertEqual(day.weekday.ja, "月耀日")
        XCTAssertEqual(day.weekday.id, 1)
        XCTAssertEqual(day.items.count, 2)

        let first = day.items[0]
        XCTAssertEqual(first.id, 12)
        XCTAssertEqual(first.nameCn, "人形电脑天使心")
        XCTAssertEqual(first.airDate, "2002-04-02")
        XCTAssertEqual(first.eps, 27)
        XCTAssertEqual(first.epsCount, 27)
        XCTAssertEqual(first.rating?.total, 2289)
        XCTAssertEqual(first.rating?.count?["10"], 130)
        XCTAssertEqual(first.rating?.score, 7.6)
        XCTAssertEqual(first.rank, 573)
        XCTAssertEqual(first.collection?.doing, 103)
        XCTAssertEqual(first.collection?.onHold, 284)
        XCTAssertEqual(first.images?.large, "https://lain.bgm.tv/pic/cover/l/c2/0a/12_24O6L.jpg")

        let second = day.items[1]
        XCTAssertNil(second.images)
        XCTAssertNil(second.rating)
        XCTAssertNil(second.collection?.wish)
        XCTAssertEqual(second.collection?.doing, 1)
    }

    func testClientSendsGetRequestWithUserAgent() async throws {
        let session = MockURLSession { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.bgm.tv/calendar")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "test-agent/1.0")
            return (Data(self.calendarJSON.utf8), Self.httpResponse(statusCode: 200))
        }

        let days = try await CalendarClient(userAgent: "test-agent/1.0", session: session).fetchCalendar()
        XCTAssertEqual(days.count, 1)
    }

    func testClientThrowsOnUnexpectedStatusCode() async throws {
        let session = MockURLSession { _ in
            (Data(), Self.httpResponse(statusCode: 500))
        }

        do {
            _ = try await CalendarClient(session: session).fetchCalendar()
            XCTFail("Expected an error to be thrown")
        } catch let error as CalendarClientError {
            XCTAssertEqual(error, .unexpectedStatusCode(500))
        }
    }

    private static func httpResponse(statusCode: Int) -> HTTPURLResponse {
        HTTPURLResponse(
            url: URL(string: "https://api.bgm.tv/calendar")!,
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
