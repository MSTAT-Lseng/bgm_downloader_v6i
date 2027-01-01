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
        let session = makeMockSession { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.bgm.tv/v0/subjects/12")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "test-agent/1.0")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
            return (Data(self.subjectJSON.utf8), 200)
        }

        let subject = try await SubjectDetailClient(
            userAgent: "test-agent/1.0",
            accessToken: "test-token",
            session: session
        ).fetchSubject(id: 12)
        XCTAssertEqual(subject.id, 12)
    }

    func testClientOmitsAuthorizationWithoutToken() async throws {
        let session = makeMockSession { request in
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return (Data(self.subjectJSON.utf8), 200)
        }

        _ = try await SubjectDetailClient(userAgent: "test-agent/1.0", session: session)
            .fetchSubject(id: 12)
    }

    func testClientParsesAPIErrorBody() async throws {
        let errorJSON = """
        { "title": "Not Found", "description": "Subject not found",
          "details": { "error": "subject_not_found", "path": "/v0/subjects/999999" } }
        """
        let session = makeMockSession { _ in
            (Data(errorJSON.utf8), 404)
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
        let session = makeMockSession { _ in
            XCTFail("The session should not be called")
            return (Data(), 200)
        }

        do {
            _ = try await SubjectDetailClient(session: session).fetchSubject(id: 0)
            XCTFail("Expected an error to be thrown")
        } catch let error as SubjectDetailClientError {
            XCTAssertEqual(error, .invalidSubjectID(0))
        }
    }

    func testClientFetchesCharactersAndActors() async throws {
        let json = """
        [
          {
            "id": 1, "name": "A", "summary": "Character summary", "type": 1, "relation": "主角",
            "images": { "large": "l", "medium": "m", "small": "s", "grid": "g" },
            "actors": [
              {
                "id": 10, "name": "Actor A", "type": 1, "career": ["seiyu", "artist"],
                "images": null, "short_summary": "Actor summary", "locked": false
              },
              {
                "id": 11, "name": "Actor B", "type": 1, "career": [],
                "images": { "large": "al", "medium": "am", "small": "as", "grid": "ag" },
                "short_summary": "", "locked": true
              }
            ]
          },
          { "id": 2, "name": "B", "summary": "", "type": 4, "relation": "配角", "images": null }
        ]
        """
        let session = makeMockSession { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.bgm.tv/v0/subjects/12/characters")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "test-agent/1.0")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
            return (Data(json.utf8), 200)
        }

        let characters = try await SubjectDetailClient(
            userAgent: "test-agent/1.0",
            accessToken: "test-token",
            session: session
        ).fetchCharacters(subjectID: 12)

        XCTAssertEqual(characters.map(\.id), [1, 2])
        let first = try XCTUnwrap(characters.first)
        XCTAssertEqual(first.name, "A")
        XCTAssertEqual(first.summary, "Character summary")
        XCTAssertEqual(first.relation, "主角")
        XCTAssertEqual(first.images?.medium, "m")
        XCTAssertEqual(first.actors.map(\.id), [10, 11])
        let actor = try XCTUnwrap(first.actors.first)
        XCTAssertEqual(actor.career, ["seiyu", "artist"])
        XCTAssertEqual(actor.shortSummary, "Actor summary")
        XCTAssertNil(actor.images)
        XCTAssertEqual(first.actors.last?.images?.grid, "ag")
        XCTAssertEqual(first.actors.last?.locked, true)
        let last = try XCTUnwrap(characters.last)
        XCTAssertEqual(last.type, 4)
        XCTAssertNil(last.images)
        XCTAssertTrue(last.actors.isEmpty)
    }

    func testClientAcceptsEmptyCharacterList() async throws {
        let session = makeMockSession { request in
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return (Data("[]".utf8), 200)
        }
        let characters = try await SubjectDetailClient(session: session).fetchCharacters(subjectID: 12)
        XCTAssertTrue(characters.isEmpty)
    }

    func testClientRejectsInvalidCharacterSubjectID() async throws {
        let session = makeMockSession { _ in
            XCTFail("Invalid subject IDs must fail before sending a request")
            throw URLError(.badURL)
        }
        do {
            _ = try await SubjectDetailClient(session: session).fetchCharacters(subjectID: 0)
            XCTFail("Expected an invalid subject ID error")
        } catch let error as SubjectDetailClientError {
            XCTAssertEqual(error, .invalidSubjectID(0))
        }
    }

    func testClientPropagatesCharacterAPIError() async throws {
        let session = makeMockSession { _ in
            let json = #"{"title":"Not Found","description":"Subject not found"}"#
            return (Data(json.utf8), 404)
        }
        do {
            _ = try await SubjectDetailClient(session: session).fetchCharacters(subjectID: 12)
            XCTFail("Expected a structured API error")
        } catch let error as SubjectDetailClientError {
            let body = SubjectDetailAPIError(title: "Not Found", description: "Subject not found", details: nil)
            XCTAssertEqual(error, .apiError(statusCode: 404, error: body))
        }
    }

    func testCharacterAndImageDisplayHelpers() {
        let images = SubjectPersonImages(
            large: "http://lain.bgm.tv/pic/crt/l/1.jpg",
            medium: "http://lain.bgm.tv/pic/crt/m/1.jpg",
            small: "http://lain.bgm.tv/pic/crt/s/1.jpg",
            grid: "http://lain.bgm.tv/pic/crt/g/1.jpg"
        )
        XCTAssertEqual(images.preferredAvatarURL?.absoluteString, "https://lain.bgm.tv/pic/crt/m/1.jpg")
        XCTAssertEqual(images.preferredDetailImageURL?.absoluteString, "https://lain.bgm.tv/pic/crt/l/1.jpg")

        let actor = SubjectCharacterActor(
            id: 1,
            name: "  花泽香菜 ",
            type: 1,
            career: ["seiyu"],
            images: nil,
            shortSummary: "",
            locked: false
        )
        let withBoth = SubjectCharacter(
            id: 10,
            name: "  立华奏 ",
            summary: "第一行\r\n第二行\r第三行 ",
            type: 1,
            images: images,
            relation: " 主角 ",
            actors: [actor]
        )
        XCTAssertEqual(withBoth.displayName, "立华奏")
        XCTAssertEqual(withBoth.trimmedRelation, "主角")
        XCTAssertEqual(withBoth.primaryActorName, "花泽香菜")
        XCTAssertEqual(withBoth.subtitleText, "主角 · 花泽香菜")
        XCTAssertEqual(withBoth.normalizedSummary, "第一行\n第二行\n第三行")
        XCTAssertEqual(withBoth.characterTypeDisplayName, "角色")

        let roleOnly = SubjectCharacter(
            id: 11,
            name: "",
            summary: "",
            type: 2,
            images: nil,
            relation: "配角",
            actors: []
        )
        XCTAssertEqual(roleOnly.displayName, "未知角色")
        XCTAssertEqual(roleOnly.subtitleText, "配角")
        XCTAssertEqual(roleOnly.characterTypeDisplayName, "机体")

        let actorOnly = SubjectCharacter(
            id: 12,
            name: "C",
            summary: "",
            type: 3,
            images: nil,
            relation: "  ",
            actors: [actor]
        )
        XCTAssertEqual(actorOnly.subtitleText, "花泽香菜")
        XCTAssertEqual(actorOnly.characterTypeDisplayName, "舰船")

        let emptySubtitle = SubjectCharacter(
            id: 13,
            name: "D",
            summary: "",
            type: 4,
            images: nil,
            relation: "",
            actors: []
        )
        XCTAssertEqual(emptySubtitle.subtitleText, "")
        XCTAssertEqual(emptySubtitle.characterTypeDisplayName, "组织")
    }

    func testColorAnalyzerLocksDarkCoverToDarkMode() throws {
        let bytes = makeSolidRGBA(r: 32, g: 24, b: 56, width: 16, height: 16)
        let palette = try XCTUnwrap(SubjectCoverColorAnalyzer.analyze(rgbaBytes: bytes, width: 16, height: 16))

        XCTAssertTrue(palette.locksToDarkMode)
        XCTAssertLessThanOrEqual(SubjectCoverColorAnalyzer.relativeLuminance(palette.darkBackground), 0.055)
        XCTAssertGreaterThanOrEqual(
            SubjectCoverColorAnalyzer.contrastRatio(palette.darkAccent, palette.darkBackground),
            4.5
        )
        XCTAssertEqual(
            palette.darkButtonForeground,
            SubjectRGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        )
        XCTAssertGreaterThanOrEqual(
            SubjectCoverColorAnalyzer.contrastRatio(palette.darkButtonForeground, palette.darkButtonBackground),
            3.7
        )
        XCTAssertGreaterThanOrEqual(
            SubjectCoverColorAnalyzer.contrastRatio(palette.darkButtonBackground, palette.darkBackground),
            2.0
        )
    }

    func testColorAnalyzerBuildsDualThemesForLightChromaticCovers() throws {
        let sampleColors: [(UInt8, UInt8, UInt8)] = [
            (135, 206, 250), // sky blue
            (255, 240, 120), // pastel yellow
        ]

        for (r, g, b) in sampleColors {
            let bytes = makeSolidRGBA(r: r, g: g, b: b, width: 16, height: 16)
            let palette = try XCTUnwrap(SubjectCoverColorAnalyzer.analyze(rgbaBytes: bytes, width: 16, height: 16))

            XCTAssertFalse(palette.locksToDarkMode)
            XCTAssertNotEqual(palette.lightBackground, palette.darkBackground)
            XCTAssertGreaterThanOrEqual(SubjectCoverColorAnalyzer.relativeLuminance(palette.lightBackground), 0.78)
            XCTAssertLessThanOrEqual(SubjectCoverColorAnalyzer.relativeLuminance(palette.darkBackground), 0.055)
            XCTAssertGreaterThanOrEqual(
                SubjectCoverColorAnalyzer.contrastRatio(palette.lightAccent, palette.lightBackground),
                4.5
            )
            XCTAssertGreaterThanOrEqual(
                SubjectCoverColorAnalyzer.contrastRatio(palette.darkAccent, palette.darkBackground),
                4.5
            )
            XCTAssertEqual(
                palette.darkButtonForeground,
                SubjectRGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
            )
            XCTAssertGreaterThanOrEqual(
                SubjectCoverColorAnalyzer.contrastRatio(palette.darkButtonForeground, palette.darkButtonBackground),
                3.7
            )
            XCTAssertGreaterThanOrEqual(
                SubjectCoverColorAnalyzer.contrastRatio(palette.darkButtonBackground, palette.darkBackground),
                2.0
            )
            XCTAssertEqual(
                palette.lightButtonForeground,
                SubjectRGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
            )
            let lightButtonLuminance = SubjectCoverColorAnalyzer.relativeLuminance(palette.lightButtonBackground)
            XCTAssertGreaterThanOrEqual(lightButtonLuminance, 0.15)
            XCTAssertLessThanOrEqual(lightButtonLuminance, 0.24)
            XCTAssertGreaterThanOrEqual(
                SubjectCoverColorAnalyzer.contrastRatio(palette.lightButtonForeground, palette.lightButtonBackground),
                3.7
            )
        }
    }

    func testColorAnalyzerLightensDarkDominantColorForLightModeButton() throws {
        // Light overall image (white background) with a 25% deep crimson/navy chromatic patch.
        let width = 16
        let height = 16
        let patches: [(UInt8, UInt8, UInt8)] = [
            (92, 18, 28),  // deep crimson
            (18, 28, 86),  // deep navy
        ]

        for (pr, pg, pb) in patches {
            var bytes = makeSolidRGBA(r: 250, g: 250, b: 250, width: width, height: height)
            for y in 0..<8 {
                for x in 0..<8 {
                    let offset = (y * width + x) * 4
                    bytes[offset] = pr
                    bytes[offset + 1] = pg
                    bytes[offset + 2] = pb
                    bytes[offset + 3] = 255
                }
            }
            let palette = try XCTUnwrap(SubjectCoverColorAnalyzer.analyze(rgbaBytes: bytes, width: width, height: height))

            XCTAssertFalse(palette.locksToDarkMode)
            XCTAssertEqual(
                palette.lightButtonForeground,
                SubjectRGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
            )
            let lightButtonLuminance = SubjectCoverColorAnalyzer.relativeLuminance(palette.lightButtonBackground)
            XCTAssertGreaterThanOrEqual(lightButtonLuminance, 0.15)
            XCTAssertLessThanOrEqual(lightButtonLuminance, 0.24)
            XCTAssertGreaterThanOrEqual(
                SubjectCoverColorAnalyzer.contrastRatio(palette.lightButtonForeground, palette.lightButtonBackground),
                3.7
            )
        }
    }

    func testColorAnalyzerHandlesMonochromeCovers() throws {
        let lightBytes = makeSolidRGBA(r: 240, g: 240, b: 240, width: 12, height: 12)
        let lightPalette = try XCTUnwrap(SubjectCoverColorAnalyzer.analyze(rgbaBytes: lightBytes, width: 12, height: 12))
        XCTAssertFalse(lightPalette.locksToDarkMode)
        XCTAssertFalse(SubjectCoverColorAnalyzer.relativeLuminance(lightPalette.lightBackground).isNaN)
        XCTAssertGreaterThanOrEqual(
            SubjectCoverColorAnalyzer.contrastRatio(lightPalette.lightAccent, lightPalette.lightBackground),
            4.5
        )
        XCTAssertGreaterThanOrEqual(
            SubjectCoverColorAnalyzer.contrastRatio(lightPalette.darkAccent, lightPalette.darkBackground),
            4.5
        )
        XCTAssertEqual(
            lightPalette.darkButtonForeground,
            SubjectRGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        )
        XCTAssertGreaterThanOrEqual(
            SubjectCoverColorAnalyzer.contrastRatio(lightPalette.darkButtonForeground, lightPalette.darkButtonBackground),
            3.7
        )
        XCTAssertGreaterThanOrEqual(
            SubjectCoverColorAnalyzer.contrastRatio(lightPalette.darkButtonBackground, lightPalette.darkBackground),
            2.0
        )
        XCTAssertEqual(
            lightPalette.lightButtonForeground,
            SubjectRGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        )
        let monochromeLightButtonLuminance = SubjectCoverColorAnalyzer.relativeLuminance(lightPalette.lightButtonBackground)
        XCTAssertGreaterThanOrEqual(monochromeLightButtonLuminance, 0.15)
        XCTAssertLessThanOrEqual(monochromeLightButtonLuminance, 0.24)
        XCTAssertGreaterThanOrEqual(
            SubjectCoverColorAnalyzer.contrastRatio(lightPalette.lightButtonForeground, lightPalette.lightButtonBackground),
            3.7
        )

        let darkBytes = makeSolidRGBA(r: 20, g: 20, b: 20, width: 12, height: 12)
        let darkPalette = try XCTUnwrap(SubjectCoverColorAnalyzer.analyze(rgbaBytes: darkBytes, width: 12, height: 12))
        XCTAssertTrue(darkPalette.locksToDarkMode)
        XCTAssertFalse(SubjectCoverColorAnalyzer.relativeLuminance(darkPalette.darkBackground).isNaN)
        XCTAssertGreaterThanOrEqual(
            SubjectCoverColorAnalyzer.contrastRatio(darkPalette.darkAccent, darkPalette.darkBackground),
            4.5
        )
        XCTAssertEqual(
            darkPalette.darkButtonForeground,
            SubjectRGBAColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        )
        XCTAssertGreaterThanOrEqual(
            SubjectCoverColorAnalyzer.contrastRatio(darkPalette.darkButtonForeground, darkPalette.darkButtonBackground),
            3.7
        )
        XCTAssertGreaterThanOrEqual(
            SubjectCoverColorAnalyzer.contrastRatio(darkPalette.darkButtonBackground, darkPalette.darkBackground),
            2.0
        )
    }

    private func makeSolidRGBA(r: UInt8, g: UInt8, b: UInt8, width: Int, height: Int) -> [UInt8] {
        var bytes = [UInt8]()
        bytes.reserveCapacity(width * height * 4)
        for _ in 0..<(width * height) {
            bytes.append(r)
            bytes.append(g)
            bytes.append(b)
            bytes.append(255)
        }
        return bytes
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
        let session = makeMockSession { request in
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
            return (Data(self.episodesJSON.utf8), 200)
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
        let session = makeMockSession { request in
            let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false))
            let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })
            XCTAssertEqual(query["subject_id"], "12")
            XCTAssertEqual(query["limit"], "100")
            XCTAssertEqual(query["offset"], "0")
            XCTAssertNil(query["type"])
            return (Data(self.episodesJSON.utf8), 200)
        }

        _ = try await SubjectDetailClient(userAgent: "test-agent/1.0", session: session)
            .fetchEpisodes(subjectID: 12)
    }

    func testClientRejectsInvalidEpisodeParameters() async throws {
        let session = makeMockSession { _ in
            XCTFail("The session should not be called")
            return (Data(), 200)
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

    private func makeMockSession(_ handler: @escaping MockURLProtocol.Handler) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let id = UUID().uuidString
        configuration.httpAdditionalHeaders = [MockURLProtocol.sessionHeader: id]
        MockURLProtocol.setHandler(handler, for: id)
        let session = URLSession(configuration: configuration)
        addTeardownBlock {
            session.invalidateAndCancel()
            MockURLProtocol.setHandler(nil, for: id)
        }
        return session
    }
}

/// Intercept URLSession's async requests without overriding Foundation extension methods.
private final class MockURLProtocol: URLProtocol {
    typealias Handler = (URLRequest) throws -> (data: Data, statusCode: Int)
    static let sessionHeader = "X-Mock-Session"
    private static let lock = NSLock()
    private static var handlers: [String: Handler] = [:]

    static func setHandler(_ handler: Handler?, for id: String) {
        lock.withLock { handlers[id] = handler }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            guard let id = request.value(forHTTPHeaderField: Self.sessionHeader),
                  let handler = Self.lock.withLock({ Self.handlers[id] }) else {
                throw URLError(.resourceUnavailable)
            }
            let (data, statusCode) = try handler(request)
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil) else {
                throw URLError(.badServerResponse)
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
