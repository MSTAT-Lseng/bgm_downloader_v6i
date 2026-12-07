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

    func testOrderingStartsFromCurrentWeekday() {
        let days = (1...7).map { id in
            CalendarDay(
                weekday: CalendarWeekday(en: "D\(id)", cn: "星期\(id)", ja: "", id: id),
                items: []
            )
        }

        let fromThursday = CalendarOrdering.orderedDays(days, startingWeekday: 4)
        XCTAssertEqual(fromThursday.map(\.weekday.id), [4, 5, 6, 7, 1, 2, 3])

        let fromSunday = CalendarOrdering.orderedDays(days, startingWeekday: 7)
        XCTAssertEqual(fromSunday.map(\.weekday.id), [7, 1, 2, 3, 4, 5, 6])

        let fromMonday = CalendarOrdering.orderedDays(days, startingWeekday: 1)
        XCTAssertEqual(fromMonday.map(\.weekday.id), [1, 2, 3, 4, 5, 6, 7])
    }

    func testBangumiWeekdayConversionFromDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))

        // 2026-12-07 is Monday; 2026-12-10 is Thursday; 2026-12-13 is Sunday.
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 7)))
        let thursday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 10)))
        let sunday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 13)))

        XCTAssertEqual(CalendarOrdering.bangumiWeekday(for: monday, calendar: calendar), 1)
        XCTAssertEqual(CalendarOrdering.bangumiWeekday(for: thursday, calendar: calendar), 4)
        XCTAssertEqual(CalendarOrdering.bangumiWeekday(for: sunday, calendar: calendar), 7)
    }

    func testSubjectDisplayTitleAndCoverURL() {
        let withChineseAndHTTP = CalendarSubject(
            id: 1,
            url: "https://bgm.tv/subject/1",
            type: 2,
            name: "Original Name",
            nameCn: "中文标题",
            summary: "",
            airDate: "2026-01-01",
            airWeekday: 4,
            images: CalendarImages(
                large: "http://lain.bgm.tv/pic/cover/l/1.jpg",
                common: "http://lain.bgm.tv/pic/cover/c/1.jpg",
                medium: nil,
                small: nil,
                grid: nil
            ),
            eps: nil,
            epsCount: nil,
            rating: nil,
            rank: nil,
            collection: nil
        )
        XCTAssertEqual(withChineseAndHTTP.displayTitle, "中文标题")
        XCTAssertEqual(
            withChineseAndHTTP.preferredCoverURL?.absoluteString,
            "https://lain.bgm.tv/pic/cover/c/1.jpg"
        )

        let fallbackTitleAndNoCover = CalendarSubject(
            id: 2,
            url: "https://bgm.tv/subject/2",
            type: 2,
            name: "Original Name",
            nameCn: "",
            summary: "",
            airDate: "2026-01-01",
            airWeekday: 4,
            images: nil,
            eps: nil,
            epsCount: nil,
            rating: nil,
            rank: nil,
            collection: nil
        )
        XCTAssertEqual(fallbackTitleAndNoCover.displayTitle, "Original Name")
        XCTAssertNil(fallbackTitleAndNoCover.preferredCoverURL)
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
