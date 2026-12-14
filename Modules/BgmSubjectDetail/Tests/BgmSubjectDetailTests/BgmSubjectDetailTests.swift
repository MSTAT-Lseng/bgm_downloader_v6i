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

    private let episodesJSON = """
    {
      "total": 27,
      "limit": 100,
      "offset": 0,
      "data": [
        {
          "id": 8,
          "type": 0,
          "name": "蒼と白の境界線",
          "name_cn": "苍与白的边界线",
          "sort": 6,
          "ep": 6,
          "airdate": "2002-05-14",
          "comment": 12,
          "duration": "24:00",
          "desc": "简介",
          "disc": 0,
          "subject_id": 15,
          "duration_seconds": 1440
        },
        {
          "id": 9,
          "type": 1,
          "name": "Special",
          "name_cn": "",
          "sort": 1,
          "airdate": "",
          "comment": 0,
          "duration": "",
          "desc": "",
          "disc": 0
        }
      ]
    }
    """

    func testDecodeEpisodePage() throws {
        let page = try JSONDecoder().decode(SubjectEpisodePage.self, from: Data(episodesJSON.utf8))

        XCTAssertEqual(page.total, 27)
        XCTAssertEqual(page.limit, 100)
        XCTAssertEqual(page.offset, 0)
        XCTAssertEqual(page.data.count, 2)
        let first = page.data[0]
        XCTAssertEqual(first.id, 8)
        XCTAssertEqual(first.episodeType, .mainStory)
        XCTAssertEqual(first.nameCn, "苍与白的边界线")
        XCTAssertEqual(first.ep, 6)
        XCTAssertEqual(first.airdate, "2002-05-14")
        XCTAssertEqual(first.comment, 12)
        XCTAssertEqual(first.duration, "24:00")
        XCTAssertEqual(first.desc, "简介")
        XCTAssertEqual(first.disc, 0)
        XCTAssertEqual(first.subjectID, 15)
        XCTAssertEqual(first.durationSeconds, 1440)
        let second = page.data[1]
        XCTAssertEqual(second.episodeType, .special)
        XCTAssertNil(second.ep)
        XCTAssertNil(second.durationSeconds)
        XCTAssertNil(second.subjectID)
    }

    func testEpisodeDisplayHelpers() {
        let mainEpisode = SubjectEpisode(
            id: 1,
            type: 0,
            name: "蒼と白の境界線",
            nameCn: "苍与白的边界线",
            sort: 6,
            ep: 6,
            airdate: "2002-05-14",
            comment: 12,
            duration: "24:00",
            desc: "第一行\r\n第二行",
            disc: 0,
            durationSeconds: 1440,
            subjectID: 15
        )
        XCTAssertEqual(mainEpisode.displayNumber, "6")
        XCTAssertEqual(mainEpisode.episodeLabel, "第 6 话")
        XCTAssertEqual(mainEpisode.displayTitle, "苍与白的边界线")
        XCTAssertEqual(mainEpisode.distinctOriginalTitle, "蒼と白の境界線")
        XCTAssertEqual(mainEpisode.formattedDuration, "24:00")
        XCTAssertEqual(mainEpisode.normalizedDescription, "第一行\n第二行")

        let fractionalSpecial = SubjectEpisode(
            id: 2,
            type: 1,
            name: "Special",
            nameCn: "  ",
            sort: 12.5,
            ep: nil,
            airdate: "",
            comment: 0,
            duration: "",
            desc: "",
            disc: 0,
            durationSeconds: 3665,
            subjectID: nil
        )
        XCTAssertEqual(fractionalSpecial.displayNumber, "12.5")
        XCTAssertEqual(fractionalSpecial.episodeLabel, "SP 12.5")
        XCTAssertEqual(fractionalSpecial.displayTitle, "Special")
        XCTAssertNil(fractionalSpecial.distinctOriginalTitle)
        XCTAssertEqual(fractionalSpecial.formattedDuration, "1:01:05")
        XCTAssertEqual(fractionalSpecial.normalizedDescription, "")
    }

    func testEpisodeAirStatus() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3600))
        let referenceDate = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 17))
        )

        func makeEpisode(airdate: String) -> SubjectEpisode {
            SubjectEpisode(
                id: 1,
                type: 0,
                name: "",
                nameCn: "",
                sort: 1,
                ep: 1,
                airdate: airdate,
                comment: 0,
                duration: "",
                desc: "",
                disc: 0,
                durationSeconds: nil,
                subjectID: nil
            )
        }

        XCTAssertEqual(makeEpisode(airdate: "2026-12-13").airStatus(relativeTo: referenceDate, calendar: calendar), .aired)
        XCTAssertEqual(makeEpisode(airdate: "2026-12-14").airStatus(relativeTo: referenceDate, calendar: calendar), .airingToday)
        XCTAssertEqual(makeEpisode(airdate: "2026-12-15").airStatus(relativeTo: referenceDate, calendar: calendar), .upcoming)
        XCTAssertEqual(makeEpisode(airdate: "2026-11").airStatus(relativeTo: referenceDate, calendar: calendar), .aired)
        XCTAssertEqual(makeEpisode(airdate: "2026-12").airStatus(relativeTo: referenceDate, calendar: calendar), .upcoming)
        XCTAssertEqual(makeEpisode(airdate: "2025").airStatus(relativeTo: referenceDate, calendar: calendar), .aired)
        XCTAssertEqual(makeEpisode(airdate: "2026").airStatus(relativeTo: referenceDate, calendar: calendar), .upcoming)
        XCTAssertEqual(makeEpisode(airdate: "").airStatus(relativeTo: referenceDate, calendar: calendar), .upcoming)
        XCTAssertEqual(makeEpisode(airdate: "2026-02-31").airStatus(relativeTo: referenceDate, calendar: calendar), .upcoming)
    }

    func testDecodeEpisodePageToleratesMissingPaginationFields() throws {
        let json = #"{"data":[{"id":1,"type":0,"name":"n","name_cn":"","sort":1,"airdate":"","comment":0,"duration":"","desc":"","disc":0}]}"#
        let page = try JSONDecoder().decode(SubjectEpisodePage.self, from: Data(json.utf8))
        XCTAssertEqual(page.total, 0)
        XCTAssertEqual(page.limit, 0)
        XCTAssertEqual(page.offset, 0)
        XCTAssertEqual(page.data.count, 1)
    }

    func testClientFetchesEpisodesWithQueryParameters() async throws {
        let session = MockURLSession { request in
            let url = try XCTUnwrap(request.url)
            let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
            XCTAssertEqual(components.path, "/v0/episodes")
            let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })
            XCTAssertEqual(query["subject_id"], "12")
            XCTAssertEqual(query["limit"], "50")
            XCTAssertEqual(query["offset"], "10")
            XCTAssertEqual(query["type"], "0")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "test-agent/1.0")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
            return (Data(self.episodesJSON.utf8), Self.httpResponse(statusCode: 200))
        }

        let page = try await SubjectDetailClient(
            userAgent: "test-agent/1.0",
            accessToken: "test-token",
            session: session
        ).fetchEpisodes(subjectID: 12, type: 0, limit: 50, offset: 10)
        XCTAssertEqual(page.total, 27)
        XCTAssertEqual(page.data.first?.id, 8)
    }

    func testClientOmitsOptionalEpisodeParametersByDefault() async throws {
        let session = MockURLSession { request in
            let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false))
            let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })
            XCTAssertEqual(query["subject_id"], "12")
            XCTAssertEqual(query["limit"], "100")
            XCTAssertEqual(query["offset"], "0")
            XCTAssertNil(query["type"])
            return (Data(self.episodesJSON.utf8), Self.httpResponse(statusCode: 200))
        }

        _ = try await SubjectDetailClient(userAgent: "test-agent/1.0", session: session)
            .fetchEpisodes(subjectID: 12)
    }

    func testClientRejectsInvalidEpisodeParameters() async throws {
        let session = MockURLSession { _ in
            XCTFail("The session should not be called")
            return (Data(), Self.httpResponse(statusCode: 200))
        }
        let client = SubjectDetailClient(session: session)

        for (subjectID, limit, offset, expected) in [
            (0, 100, 0, SubjectDetailClientError.invalidSubjectID(0)),
            (12, 0, 0, .invalidLimit(0)),
            (12, 201, 0, .invalidLimit(201)),
            (12, 100, -1, .invalidOffset(-1))
        ] {
            do {
                _ = try await client.fetchEpisodes(subjectID: subjectID, limit: limit, offset: offset)
                XCTFail("Expected an error to be thrown")
            } catch let error as SubjectDetailClientError {
                XCTAssertEqual(error, expected)
            }
        }
    }

    private static func httpResponse(statusCode: Int) -> HTTPURLResponse {
        HTTPURLResponse(
            url: URL(string: "https://api.bgm.tv/v0/episodes")!,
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
