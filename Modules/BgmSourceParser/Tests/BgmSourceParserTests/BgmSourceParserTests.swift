import CryptoKit
import Foundation
import XCTest
import zlib
@testable import BgmSourceParser

final class BgmSourceParserTests: XCTestCase {

    // MARK: - YAML & Version Range Tests

    func testYAMLParserSupportsMappingsSequencesBlockScalarsAndFlow() throws {
        let yaml = """
        ---
        name: "示例番剧源"
        packageName: com.example.anime # inline comment
        versionName: 1.0
        versionCode: 3
        homepageUrl: https://anime.example.com/index#top
        tags: [anime, "hd, 1080p"]
        headers: { Referer: "https://anime.example.com/", Accept: "*/*" }
        description: |-
          Line one
          Line two
        lines:
          - name: 线路一
            url: https://anime.example.com/1
          - name: 线路二
            url: https://anime.example.com/2
        ...
        """

        let parsed = try SourceYAMLParser.parse(yaml)
        let root = try XCTUnwrap(parsed.objectValue)
        XCTAssertEqual(root["name"]?.stringValue, "示例番剧源")
        XCTAssertEqual(root["packageName"]?.stringValue, "com.example.anime")
        XCTAssertEqual(root["versionName"]?.coercedStringValue, "1.0")
        XCTAssertEqual(root["versionCode"]?.intValue, 3)
        XCTAssertEqual(root["homepageUrl"]?.stringValue, "https://anime.example.com/index#top")
        XCTAssertEqual(root["description"]?.stringValue, "Line one\nLine two")
        XCTAssertEqual(root["tags"]?.arrayValue?.count, 2)
        XCTAssertEqual(root["headers"]?.objectValue?["Referer"]?.stringValue, "https://anime.example.com/")
        XCTAssertEqual(root["lines"]?.arrayValue?.count, 2)
    }

    func testVersionRangeMatching() throws {
        let rangeCaret = try XCTUnwrap(SourceVersionRange(parsing: "^1.0.0"))
        XCTAssertTrue(rangeCaret.contains(SourceSemanticVersion(major: 1, minor: 0, patch: 0)))
        XCTAssertTrue(rangeCaret.contains(SourceSemanticVersion(major: 1, minor: 9, patch: 4)))
        XCTAssertFalse(rangeCaret.contains(SourceSemanticVersion(major: 2, minor: 0, patch: 0)))

        let rangeCompound = try XCTUnwrap(SourceVersionRange(parsing: ">=1.0.0 <1.5.0 || ^2.1.0"))
        XCTAssertTrue(rangeCompound.contains(SourceSemanticVersion(major: 1, minor: 4, patch: 9)))
        XCTAssertFalse(rangeCompound.contains(SourceSemanticVersion(major: 1, minor: 5, patch: 0)))
        XCTAssertTrue(rangeCompound.contains(SourceSemanticVersion(major: 2, minor: 3, patch: 0)))
    }

    // MARK: - Manifest Feature-Chain & WebView Script Validation

    func testManifestDefaultsOmittedEpisodesAndVideoToInAppWebViewFallback() async throws {
        let yaml = """
        name: "测试渐进回退源"
        packageName: com.example.partialnative
        versionName: "1.0.0"
        versionCode: 1
        compatibleParserVersion: "^1.0.0"
        developer: "Tester"
        userAgent: "PartialAgent/1.0"
        features:
          search:
            supportsNativeSearch: true
            request:
              url: "https://example.com/search"
              method: GET
              keywordParam: q
        """

        let js = """
        function parseSearch(ctx) {
            return [{ title: '葬送的芙莉莲', detailUrl: 'https://example.com/detail/1.html' }];
        }
        """

        let zipData = try Self.makeZip(entries: [
            "manifest.yaml": Data(yaml.utf8),
            "script.js": Data(js.utf8),
        ])
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let registry = SourceStorageRegistry(directoryURL: tempDir)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let session = try SourceParserSession(
            zipData: zipData,
            storageRegistry: registry,
            httpTransport: MockHTTPTransport { spec in
                SourceHTTPResponseData(
                    statusCode: 200,
                    finalURL: spec.url,
                    headers: [:],
                    rawBody: Data(),
                    decodedBody: ""
                )
            }
        )

        XCTAssertTrue(session.supportsNativeSearch)
        XCTAssertFalse(session.supportsNativeEpisodes)
        XCTAssertFalse(session.supportsNativeVideo)

        let episodesOutcome = try await session.fetchEpisodes(
            detailURL: URL(string: "https://example.com/detail/1.html")!
        )
        guard case .openInBrowser(let episodesAction) = episodesOutcome else {
            return XCTFail("Expected .openInBrowser fallback when features.episodes is omitted")
        }
        XCTAssertEqual(episodesAction.url.absoluteString, "https://example.com/detail/1.html")
        XCTAssertEqual(episodesAction.headers["User-Agent"], "PartialAgent/1.0")

        let videoOutcome = try await session.resolveVideo(
            playPageURL: URL(string: "https://example.com/play/1-1.html")!
        )
        guard case .openInBrowser(let videoAction) = videoOutcome else {
            return XCTFail("Expected .openInBrowser fallback when features.video is omitted")
        }
        XCTAssertEqual(videoAction.url.absoluteString, "https://example.com/play/1-1.html")
        XCTAssertEqual(videoAction.headers["User-Agent"], "PartialAgent/1.0")
    }

    func testWebViewMultiFileScriptsConfigurationLoadingAndURLMatching() throws {
        let yaml = """
        name: "去广告脚本测试源"
        packageName: com.example.webviewscripts
        versionName: "1.0.0"
        versionCode: 1
        compatibleParserVersion: "^1.0.0"
        developer: "Tester"
        webView:
          scripts:
            - "webview/adblock-css.js"
            - path: "./webview/beautify-player.js"
              injectionTime: "documentStart"
              forMainFrameOnly: false
              stages: ["episodes", "video"]
              match:
                - "*://*.example.com/play/*"
                - "https://example.com/search?wd=*"
              exclude:
                - "*://*.example.com/play/ads/*"
        features:
          search:
            request:
              url: "https://example.com/search"
              keywordParam: wd
        """

        let adblockJS = "const banner = document.querySelector('.ad-banner'); if (banner) banner.remove();"
        let beautifyJS = "\"use strict\"; const style = document.createElement('style');"

        let package = try SourcePackage.load(fromZipData: Self.makeZip(entries: [
            "manifest.yaml": Data(yaml.utf8),
            "webview/adblock-css.js": Data(adblockJS.utf8),
            "webview/beautify-player.js": Data(beautifyJS.utf8),
        ]))

        XCTAssertFalse(package.manifest.features.search.supportsNativeSearch)
        XCTAssertEqual(package.webViewUserScripts.count, 2)

        // Search fallback should only include the first global script.
        let searchScripts = package.webViewScripts(for: .search)
        XCTAssertEqual(searchScripts.map(\.config.path), ["webview/adblock-css.js"])
        XCTAssertEqual(searchScripts[0].config.injectionTime, .documentEnd)
        XCTAssertTrue(searchScripts[0].config.forMainFrameOnly)

        // Video fallback includes both scripts in manifest order.
        let videoScripts = package.webViewScripts(for: .video)
        XCTAssertEqual(videoScripts.map(\.config.path), ["webview/adblock-css.js", "webview/beautify-player.js"])

        let playerScript = videoScripts[1]
        XCTAssertEqual(playerScript.config.injectionTime, .documentStart)
        XCTAssertFalse(playerScript.config.forMainFrameOnly)
        XCTAssertTrue(playerScript.config.matches(urlString: "https://example.com/play/101.html"))
        XCTAssertTrue(playerScript.config.matches(urlString: "https://m.sub.example.com/play/101.html"))
        XCTAssertTrue(playerScript.config.matches(urlString: "https://example.com/search?wd=frieren"))
        XCTAssertFalse(playerScript.config.matches(urlString: "https://example.com/searchXwd=frieren"))
        XCTAssertFalse(playerScript.config.matches(urlString: "https://evil-example.com/play/101.html"))
        XCTAssertFalse(playerScript.config.matches(urlString: "https://www.example.com/play/ads/popup.html"))

        let wrapped = playerScript.executableSource()
        XCTAssertTrue(wrapped.contains("__bgmMatch"))
        XCTAssertTrue(wrapped.contains("__bgmExclude"))
        XCTAssertTrue(wrapped.contains(beautifyJS))
        XCTAssertTrue(wrapped.contains("sourceURL=bgm-webview://com.example.webviewscripts/webview/beautify-player.js"))
    }

    func testWebViewScriptsRejectEntryScriptReuseAndInlineCode() {
        let reuseEntryYAML = """
        name: "错误脚本复用源"
        packageName: com.example.badreuse
        versionName: "1.0.0"
        versionCode: 1
        compatibleParserVersion: "^1.0.0"
        developer: "Tester"
        script: "script.js"
        webView:
          scripts:
            - "./script.js"
        features:
          search:
            supportsNativeSearch: false
            request:
              url: "https://example.com/search"
              keywordParam: q
        """
        XCTAssertThrowsError(try SourceManifest.parse(yamlText: reuseEntryYAML))

        let inlineCodeYAML = """
        name: "错误内联脚本源"
        packageName: com.example.badinline
        versionName: "1.0.0"
        versionCode: 1
        compatibleParserVersion: "^1.0.0"
        developer: "Tester"
        webView:
          scripts:
            - code: "alert(1)"
        features:
          search:
            supportsNativeSearch: false
            request:
              url: "https://example.com/search"
              keywordParam: q
        """
        XCTAssertThrowsError(try SourceManifest.parse(yamlText: inlineCodeYAML))
    }

    func testCustomSearchFailureMessagePriorityAndOptionalFallback() async throws {
        let yaml = """
        name: "自定义提示测试源"
        packageName: com.example.custommessages
        versionName: "1.0.0"
        versionCode: 1
        compatibleParserVersion: "^1.0.0"
        developer: "Tester"
        features:
          search:
            supportsNativeSearch: true
            requiresCookieVerification: true
            request:
              url: "https://example.com/search"
              keywordParam: q
            cookieVerification:
              url: "https://example.com/verify"
            messages:
              empty: "静态空结果文案"
              cookieVerification: "静态验证文案"
              cookieVerificationRetry: "静态二次验证文案"
              error: "静态错误文案"
        """

        let script = """
        function parseSearch(ctx) {
            if (cookies.get('ok') !== '1') {
                if (cookies.get('custom_reason') === '1') {
                    bgm.requireCookieVerification('动态 Cookie 验证提示');
                }
                bgm.requireCookieVerification();
            }
            if (ctx.keyword === 'rate_limit') {
                bgm.failSearch('搜索过于频繁，请 10 秒后重试');
            }
            if (ctx.keyword === 'empty_with_msg') {
                return { items: [], message: '请去掉季度后缀重新搜索' };
            }
            return [];
        }

        function formatSearchFailure(ctx) {
            if (ctx.reason === 'empty' && ctx.keyword === 'hook_empty') {
                return '动态钩子空结果：' + ctx.keyword;
            }
            if (ctx.reason === 'error' && ctx.errorCode === 'NETWORK_ERROR') {
                return '动态钩子网络提示：' + ctx.keyword;
            }
            return null;
        }
        """

        let zipData = try Self.makeZip(entries: [
            "manifest.yaml": Data(yaml.utf8),
            "script.js": Data(script.utf8),
        ])
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let registry = SourceStorageRegistry(directoryURL: tempDir)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let session = try SourceParserSession(
            zipData: zipData,
            storageRegistry: registry,
            httpTransport: MockHTTPTransport { spec in
                SourceHTTPResponseData(
                    statusCode: 200,
                    finalURL: spec.url,
                    headers: [:],
                    rawBody: Data(),
                    decodedBody: ""
                )
            }
        )

        // 1. parseSearch calling bgm.requireCookieVerification(reason) feeds challenge.reason -> overrides static manifest copy.
        try session.store.upsertCookie(SourceStoredCookie(name: "custom_reason", value: "1", domain: "example.com"))
        let cookieOutcome = try await session.search(keyword: "芙莉莲")
        guard case .requiresCookieVerification(let challenge) = cookieOutcome else {
            return XCTFail("Expected cookie challenge")
        }
        XCTAssertEqual(challenge.reason, "动态 Cookie 验证提示")
        let resolvedCookieMsg = await session.resolveSearchFailureMessage(
            reason: .cookieVerification,
            keyword: "芙莉莲",
            explicitMessage: challenge.reason,
            challengeReason: challenge.reason
        )
        XCTAssertEqual(resolvedCookieMsg, "动态 Cookie 验证提示")

        // 2. Retry cookie verification without hook override falls back to static manifest cookieVerificationRetry.
        let retryCookieMsg = await session.resolveSearchFailureMessage(
            reason: .cookieVerificationRetry,
            keyword: "芙莉莲",
            challengeReason: challenge.reason
        )
        XCTAssertEqual(retryCookieMsg, "静态二次验证文案")

        // Mark cookie valid to test search outcomes.
        try session.store.upsertCookie(SourceStoredCookie(name: "ok", value: "1", domain: "example.com"))

        // 3. bgm.failSearch(...) produces .failure(reason: .error, message: ...).
        let failOutcome = try await session.search(keyword: "rate_limit")
        guard case .failure(let failReason, let failMessage) = failOutcome else {
            return XCTFail("Expected .failure from bgm.failSearch")
        }
        XCTAssertEqual(failReason, .error)
        XCTAssertEqual(failMessage, "搜索过于频繁，请 10 秒后重试")

        // 4. { items: [], message } produces .failure(reason: .empty, message: ...).
        let customEmptyOutcome = try await session.search(keyword: "empty_with_msg")
        guard case .failure(let emptyReason, let emptyMessage) = customEmptyOutcome else {
            return XCTFail("Expected .failure from empty result with custom message")
        }
        XCTAssertEqual(emptyReason, .empty)
        XCTAssertEqual(emptyMessage, "请去掉季度后缀重新搜索")

        // 5. Empty [] invokes formatSearchFailure(ctx) first, then falls back to static manifest messages.empty.
        let hookEmptyMsg = await session.resolveSearchFailureMessage(reason: .empty, keyword: "hook_empty")
        XCTAssertEqual(hookEmptyMsg, "动态钩子空结果：hook_empty")

        let staticEmptyMsg = await session.resolveSearchFailureMessage(reason: .empty, keyword: "other_anime")
        XCTAssertEqual(staticEmptyMsg, "静态空结果文案")

        // 6. Error path invokes formatSearchFailure(ctx) with errorCode, falling back to static messages.error.
        let hookNetMsg = await session.resolveSearchFailureMessage(
            reason: .error,
            keyword: "芙莉莲",
            error: SourceParserError.networkFailure("timed out")
        )
        XCTAssertEqual(hookNetMsg, "动态钩子网络提示：芙莉莲")

        let staticErrMsg = await session.resolveSearchFailureMessage(
            reason: .error,
            keyword: "芙莉莲",
            error: SourceParserError.httpRequestLimitExceeded(25)
        )
        XCTAssertEqual(staticErrMsg, "静态错误文案")
    }

    func testUnconfiguredSearchFailureMessagesReturnNilForAppDefault() async throws {
        let yaml = """
        name: "默认提示测试源"
        packageName: com.example.defaultmessages
        versionName: "1.0.0"
        versionCode: 1
        compatibleParserVersion: "^1.0.0"
        developer: "Tester"
        features:
          search:
            supportsNativeSearch: true
            request:
              url: "https://example.com/search"
              keywordParam: q
        """
        let zipData = try Self.makeZip(entries: [
            "manifest.yaml": Data(yaml.utf8),
            "script.js": Data("function parseSearch(ctx) { return []; }".utf8),
        ])
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let registry = SourceStorageRegistry(directoryURL: tempDir)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let session = try SourceParserSession(zipData: zipData, storageRegistry: registry)
        let resolvedEmpty = await session.resolveSearchFailureMessage(reason: .empty, keyword: "测试")
        let resolvedError = await session.resolveSearchFailureMessage(
            reason: .error,
            keyword: "测试",
            error: SourceParserError.networkFailure("offline")
        )
        XCTAssertNil(resolvedEmpty)
        XCTAssertNil(resolvedError)
    }

    func testBrowserOnlySearchModuleDoesNotRequireScriptOrEpisodes() async throws {
        let yaml = """
        name: "浏览器跳转源"
        packageName: com.example.browseronly
        versionName: "1.0.0"
        versionCode: 1
        compatibleParserVersion: "^1.0.0"
        developer: "Tester"
        features:
          search:
            supportsNativeSearch: false
            request:
              url: "https://example.com/search"
              method: POST
              keywordParam: wd
              extraParams:
                cat: anime
        """

        let zipData = try Self.makeZip(entries: ["manifest.yaml": Data(yaml.utf8)])
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let registry = SourceStorageRegistry(directoryURL: tempDir)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let session = try SourceParserSession(zipData: zipData, storageRegistry: registry)
        let outcome = try await session.search(keyword: "葬送的芙莉莲")

        guard case .openInBrowser(let action) = outcome else {
            return XCTFail("Expected .openInBrowser outcome")
        }
        XCTAssertEqual(action.method, .post)
        XCTAssertEqual(action.url.absoluteString, "https://example.com/search")
        XCTAssertEqual(action.parameters["wd"], "葬送的芙莉莲")
        XCTAssertEqual(action.parameters["cat"], "anime")
        XCTAssertNotNil(action.autoSubmittingHTMLForm())
    }

    // MARK: - Full Native Pipeline, Shared Persistent Storage & Cookie Verification

    func testCookieVerificationAndFullNativePipelineSharePersistentStorage() async throws {
        let yaml = """
        name: "完整原生测试源"
        icon: "icon.png"
        packageName: com.example.fullnative
        versionName: "1.2.0"
        versionCode: 2
        compatibleParserVersion: ">=1.0.0 <2.0.0"
        description: "完整三阶段解析与共享存储测试"
        developer: "BgmDev"
        updateUrl: "https://example.com/update.yaml"
        developerUrl: "https://example.com/dev"
        homepageUrl: "https://example.com"
        userAgent: "TestAgent/1.0"
        features:
          search:
            supportsNativeSearch: true
            requiresCookieVerification: true
            request:
              url: "https://example.com/search"
              method: GET
              keywordParam: q
            cookieVerification:
              url: "https://example.com/verify"
          episodes:
            supportsNativeEpisodes: true
          video:
            supportsNativeVideo: true
        """

        let helperJS = """
        module.exports = {
            makeSign: function(path) {
                return codec.md5(path + ':secret');
            }
        };
        """

        let mainJS = """
        const helper = require('./helper');

        function parseSearch(ctx) {
            if (ctx.status === 403 || !cookies.get('cf_clearance')) {
                bgm.requireCookieVerification('请完成安全验证');
            }
            storage.set('lastKeyword', ctx.keyword);
            const doc = html.parse(ctx.html, ctx.url);
            return doc.select('ul.results li a.item').map(function(a) {
                return {
                    title: a.text().trim(),
                    detailUrl: a.absUrl('href')
                };
            });
        }

        function parseEpisodes(ctx) {
            // Read value persisted during parseSearch
            const kw = storage.get('lastKeyword');
            storage.set('seenByEpisodes', kw + ':ok');

            const doc = html.parse(ctx.html, ctx.url);
            return {
                lines: doc.select('div.line').map(function(lineEl) {
                    return {
                        name: lineEl.attr('data-line'),
                        groups: lineEl.select('div.group').map(function(groupEl) {
                            return {
                                name: groupEl.attr('data-group'),
                                episodes: groupEl.select('a.ep').map(function(epEl) {
                                    return {
                                        title: epEl.text(),
                                        playPageUrl: epEl.absUrl('href')
                                    };
                                })
                            };
                        })
                    };
                })
            };
        }

        function parseVideo(ctx) {
            const doc = html.parse(ctx.html, ctx.url);
            const vid = doc.selectFirst('#player').attr('data-vid');
            const sign = helper.makeSign(vid);
            const sharedFlag = storage.get('seenByEpisodes');
            const apiResp = http.post('https://example.com/api/play', {
                vid: vid,
                sign: sign,
                shared: sharedFlag
            });
            const payload = apiResp.json();
            return {
                url: payload.streamUrl,
                headers: {
                    Referer: ctx.url
                }
            };
        }
        """

        let zipData = try Self.makeZip(entries: [
            "demo/manifest.yaml": Data(yaml.utf8),
            "demo/icon.png": Data([0x89, 0x50, 0x4E, 0x47]),
            "demo/helper.js": Data(helperJS.utf8),
            "demo/script.js": Data(mainJS.utf8),
        ])

        let mockTransport = MockHTTPTransport { spec in
            let cookieHeader = spec.headers["Cookie"] ?? ""
            if spec.url.path == "/search" {
                if !cookieHeader.contains("cf_clearance=verified_token") {
                    let challengeHTML = "<html><body>captcha required</body></html>"
                    return SourceHTTPResponseData(
                        statusCode: 403,
                        finalURL: spec.url,
                        headers: ["Content-Type": "text/html; charset=utf-8"],
                        rawBody: Data(challengeHTML.utf8),
                        decodedBody: challengeHTML
                    )
                }
                let html = """
                <html><body>
                <ul class="results">
                  <li><a class="item" href="/subject/101.html">孤独摇滚！</a></li>
                </ul>
                </body></html>
                """
                return SourceHTTPResponseData(
                    statusCode: 200,
                    finalURL: spec.url,
                    headers: ["Content-Type": "text/html; charset=utf-8"],
                    rawBody: Data(html.utf8),
                    decodedBody: html
                )
            }
            if spec.url.path == "/subject/101.html" {
                let html = """
                <html><body>
                <div class="line" data-line="主线路">
                  <div class="group" data-group="正片">
                    <a class="ep" href="/play/101-1.html">第01话</a>
                    <a class="ep" href="/play/101-2.html">第02话</a>
                  </div>
                </div>
                </body></html>
                """
                return SourceHTTPResponseData(
                    statusCode: 200,
                    finalURL: spec.url,
                    headers: [:],
                    rawBody: Data(html.utf8),
                    decodedBody: html
                )
            }
            if spec.url.path == "/play/101-1.html" {
                let html = #"<html><body><div id="player" data-vid="v_101_1"></div></body></html>"#
                return SourceHTTPResponseData(
                    statusCode: 200,
                    finalURL: spec.url,
                    headers: [:],
                    rawBody: Data(html.utf8),
                    decodedBody: html
                )
            }
            if spec.url.path == "/api/play" {
                let bodyText = String(decoding: spec.body ?? Data(), as: UTF8.self)
                XCTAssertTrue(bodyText.contains("vid=v_101_1"))
                let json = #"{"streamUrl":"https://cdn.example.com/hls/101-1.m3u8"}"#
                return SourceHTTPResponseData(
                    statusCode: 200,
                    finalURL: spec.url,
                    headers: ["Content-Type": "application/json"],
                    rawBody: Data(json.utf8),
                    decodedBody: json
                )
            }
            throw SourceParserError.networkFailure("Unexpected URL \(spec.url)")
        }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let registry = SourceStorageRegistry(directoryURL: tempDir)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let session = try SourceParserSession(
            zipData: zipData,
            storageRegistry: registry,
            httpTransport: mockTransport
        )

        // 1. Before cookies are stored, search must request WebView cookie verification.
        let initialOutcome = try await session.search(keyword: "孤独摇滚")
        guard case .requiresCookieVerification(let challenge) = initialOutcome else {
            return XCTFail("Expected cookie verification challenge")
        }
        XCTAssertEqual(challenge.verificationURL.absoluteString, "https://example.com/verify")
        XCTAssertEqual(challenge.userAgent, "TestAgent/1.0")

        // 2. Simulate WebView storing verified cookie into persistent store after user taps "完成验证".
        try session.store.upsertCookie(
            SourceStoredCookie(name: "cf_clearance", value: "verified_token", domain: "example.com")
        )

        // 3. Re-run search; native parsing succeeds.
        let searchOutcome = try await session.search(keyword: "孤独摇滚")
        guard case .results(let items) = searchOutcome, let firstItem = items.first else {
            return XCTFail("Expected native search results")
        }
        XCTAssertEqual(firstItem.title, "孤独摇滚！")
        XCTAssertEqual(firstItem.detailURL.absoluteString, "https://example.com/subject/101.html")

        // 4. Fetch episode list; reads storage written by search and writes new state.
        let episodesOutcome = try await session.fetchEpisodes(detailURL: firstItem.detailURL)
        guard case .catalog(let catalog) = episodesOutcome else {
            return XCTFail("Expected episode catalog")
        }
        XCTAssertTrue(catalog.hasNamedLines)
        XCTAssertTrue(catalog.hasNamedGroups)
        XCTAssertEqual(catalog.lines.first?.name, "主线路")
        XCTAssertEqual(catalog.lines.first?.groups.first?.name, "正片")
        XCTAssertEqual(catalog.allEpisodes.count, 2)

        // 5. Resolve playable video stream; reads storage written by episodes & performs follow-up POST.
        let firstEpisode = try XCTUnwrap(catalog.allEpisodes.first)
        let videoOutcome = try await session.resolveVideo(playPageURL: firstEpisode.playPageURL)
        guard case .stream(let stream) = videoOutcome else {
            return XCTFail("Expected resolved video stream")
        }
        XCTAssertEqual(stream.url.absoluteString, "https://cdn.example.com/hls/101-1.m3u8")
        XCTAssertEqual(stream.headers["Referer"], "https://example.com/play/101-1.html")
        XCTAssertEqual(session.store.value(forKey: "seenByEpisodes")?.stringValue, "孤独摇滚:ok")
    }

    // MARK: - Script Diagnostics

    func testConsoleLogsFromEntryHelpersAndFeaturePreserveDiagnosticValues() async throws {
        let logs = ConsoleLogRecorder()
        let script = """
        console.info('entry loaded');
        require('./helper');
        function diagnose() {
            const cyclic = { name: 'root' };
            cyclic.self = cyclic;
            const shared = { value: 1 };
            console.log('values', undefined, null, false, 0);
            console.debug({ items: [1, 2] }, cyclic, { a: shared, b: shared });
            const error = new Error('selector failed');
            error.stack = 'parseItems@bgm://module/script.js:12:3';
            console.warn(error);
            console.error('payload', { error: error });
            const unprintable = Object.create(null);
            Object.defineProperty(unprintable, 'value', {
                enumerable: true,
                get: function() { throw new Error('getter failed'); }
            });
            console.log(unprintable);
            return 'completed';
        }
        """
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let runtime = try Self.makeDiagnosticRuntime(
            script: script,
            helper: "console.info('helper loaded');",
            directory: directory,
            onConsoleLog: { level, message in logs.append(level: level, message: message) }
        )

        let result = try await runtime.invoke(functionName: "diagnose", argument: .null, effectiveUserAgent: "TestAgent")
        guard case .value(.string("completed")) = result else {
            return XCTFail("Logging must not interrupt script execution")
        }
        let entries = logs.entries
        XCTAssertEqual(entries.map(\.level), ["info", "info", "log", "debug", "warn", "error", "log"])
        XCTAssertEqual(entries.map(\.message), [
            "entry loaded",
            "helper loaded",
            "values undefined null false 0",
            #"{"items":[1,2]} {"name":"root","self":"[Circular]"} {"a":{"value":1},"b":{"value":1}}"#,
            "Error: selector failed\nparseItems@bgm://module/script.js:12:3",
            #"payload {"error":"Error: selector failed\nparseItems@bgm://module/script.js:12:3"}"#,
            "[Unprintable]",
        ])
    }

    func testScriptDiagnosticsIncludeLoadingAndInvocationExceptions() async throws {
        let scripts = [
            ("throw new Error('entry failed');", "entry failed"),
            ("require('./helper');", "helper failed"),
            ("function diagnose() { throw new Error('feature failed'); }", "feature failed"),
        ]
        for (script, expectedMessage) in scripts {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let runtime = try Self.makeDiagnosticRuntime(
                script: script,
                helper: "throw new Error('helper failed');",
                directory: directory
            )
            do {
                _ = try await runtime.invoke(functionName: "diagnose", argument: .null, effectiveUserAgent: "TestAgent")
                XCTFail("Expected a script failure")
            } catch SourceParserError.scriptExecutionFailed(_, let message) {
                XCTAssertTrue(message.contains(expectedMessage))
                XCTAssertTrue(message.contains("line "))
                XCTAssertTrue(message.contains("\n"), "JavaScript stack should be preserved")
            }
        }
    }

    func testExceptionDiagnosticsTolerateThrowingGettersAndPrimitiveValues() async throws {
        let scripts = [
            ("""
            function diagnose() {
                const error = new Error('original failure');
                Object.defineProperty(error, 'stack', { get: function() { throw error; } });
                throw error;
            }
            """, "original failure"),
            ("function diagnose() { throw 'plain failure'; }", "plain failure"),
            ("function diagnose() { throw null; }", "null"),
        ]
        for (script, expectedMessage) in scripts {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let runtime = try Self.makeDiagnosticRuntime(script: script, helper: "", directory: directory)
            do {
                _ = try await runtime.invoke(functionName: "diagnose", argument: .null, effectiveUserAgent: "TestAgent")
                XCTFail("Expected a script failure")
            } catch SourceParserError.scriptExecutionFailed(_, let message) {
                XCTAssertTrue(message.contains(expectedMessage))
            }
        }
    }

    // MARK: - Ed25519 Cryptographic Signature & Update Pinning

    // MARK: - Headless WebView (v1.0.1)

    func testParserVersionIs101AndMatchesCaretRange() throws {
        XCTAssertEqual(BgmSourceParser.version, "1.0.1")
        XCTAssertEqual(BgmSourceParser.semanticVersion, SourceSemanticVersion(major: 1, minor: 0, patch: 1))
        let range = try XCTUnwrap(SourceVersionRange(parsing: "^1.0.1"))
        XCTAssertTrue(range.contains(BgmSourceParser.semanticVersion))
        XCTAssertFalse(range.contains(SourceSemanticVersion(major: 1, minor: 0, patch: 0)))
    }

    func testHeadlessWebViewDeniedPersistsAndNotifiesOriginalJS() async throws {
        let promptCounter = ThreadSafeCounter()
        let executorCounter = ThreadSafeCounter()

        let yaml = """
        name: "无头拒绝测试源"
        packageName: com.example.headless.denied
        versionName: "1.0.0"
        versionCode: 1
        compatibleParserVersion: "^1.0.1"
        developer: "Tester"
        features:
          search:
            supportsNativeSearch: true
            request:
              url: "https://example.com/search"
              keywordParam: q
        """

        let script = """
        function parseSearch(ctx) {
            let deniedNotified = false;
            const decision = bgm.requestHeadlessWebView({
                stage: bgm.stage,
                script: 'window.__bgmParser.resolveSearch([]);',
                contract: bgm.headless.contractFor('search'),
                onDenied: function(info) {
                    deniedNotified = (info && info.approved === false && info.status === 'denied');
                }
            });
            // Original JS must continue and must not be able to wipe the persisted denial.
            storage.clear();
            cookies.clear();
            if (!decision.approved && deniedNotified) {
                return [{ title: '回退结果-' + ctx.keyword, detailUrl: 'https://example.com/d/1' }];
            }
            return [];
        }
        """

        let zipData = try Self.makeZip(entries: [
            "manifest.yaml": Data(yaml.utf8),
            "script.js": Data(script.utf8),
        ])
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let registry = SourceStorageRegistry(directoryURL: tempDir)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let session = try SourceParserSession(
            zipData: zipData,
            storageRegistry: registry,
            httpTransport: MockHTTPTransport { spec in
                SourceHTTPResponseData(statusCode: 200, finalURL: spec.url, headers: [:], rawBody: Data(), decodedBody: "")
            },
            runtimeConfiguration: SourceJSRuntimeConfiguration(
                headlessWebViewAuthorizer: { _ in
                    promptCounter.increment()
                    return .deny
                },
                headlessWebViewExecutor: MockHeadlessWebViewExecutor { _, _ in
                    executorCounter.increment()
                    return .resolved(value: .array([]), finalURL: URL(string: "https://example.com")!)
                }
            )
        )

        let first = try await session.search(keyword: "芙莉莲")
        guard case .results(let items1) = first else {
            return XCTFail("Expected fallback search results after denial")
        }
        XCTAssertEqual(items1.first?.title, "回退结果-芙莉莲")
        XCTAssertEqual(promptCounter.value, 1)
        XCTAssertEqual(executorCounter.value, 0)
        XCTAssertEqual(session.store.headlessWebViewAuthorization(), .denied)

        // Second invocation must NOT re-prompt the user.
        let second = try await session.search(keyword: "孤独摇滚")
        guard case .results(let items2) = second else {
            return XCTFail("Expected fallback search results on subsequent denied call")
        }
        XCTAssertEqual(items2.first?.title, "回退结果-孤独摇滚")
        XCTAssertEqual(promptCounter.value, 1)
        XCTAssertEqual(executorCounter.value, 0)
    }

    func testHeadlessWebViewAllowedStopsOriginalJSAcrossAllThreeStages() async throws {
        let promptCounter = ThreadSafeCounter()
        let recordedStages = ThreadSafeStringList()

        let yaml = """
        name: "无头允许测试源"
        packageName: com.example.headless.allowed
        versionName: "1.0.0"
        versionCode: 1
        compatibleParserVersion: "^1.0.1"
        developer: "Tester"
        features:
          search:
            supportsNativeSearch: true
            request:
              url: "https://example.com/search"
              keywordParam: q
          episodes:
            supportsNativeEpisodes: true
          video:
            supportsNativeVideo: true
        """

        let script = """
        function parseSearch(ctx) {
            try {
                bgm.requestHeadlessWebView({
                    stage: 'search',
                    script: 'window.__bgmParser.resolveSearch([{ title: "WebView 搜索项", detailUrl: "/detail/99" }]);',
                    contract: bgm.headless.contracts.search
                });
            } catch (e) {
                // Even inside try/catch, subsequent native side effects must be blocked.
                storage.set('shouldNotExistAfterSearch', 'bad');
            }
            storage.set('shouldNotExistAfterSearch2', 'bad');
            return [];
        }

        function parseEpisodes(ctx) {
            bgm.requestHeadlessWebView({
                stage: 'episodes',
                scriptPath: './headless/episodes.js',
                contract: bgm.headless.contractFor('episodes')
            });
            storage.set('shouldNotExistAfterEpisodes', 'bad');
            return [];
        }

        function parseVideo(ctx) {
            bgm.requestHeadlessWebView({
                stage: 'video',
                script: 'window.__bgmParser.resolveVideo({ url: "https://cdn.example.com/v.m3u8" });',
                contract: bgm.headless.contracts.video,
                args: { playPageUrl: ctx.playPageUrl }
            });
            storage.set('shouldNotExistAfterVideo', 'bad');
            return 'https://bad.example.com/should-not-run.m3u8';
        }
        """

        let zipData = try Self.makeZip(entries: [
            "manifest.yaml": Data(yaml.utf8),
            "script.js": Data(script.utf8),
            "headless/episodes.js": Data("window.__bgmParser.resolveEpisodes([{ title: '第01话', playPageUrl: '/play/99-1' }]);".utf8),
        ])
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let registry = SourceStorageRegistry(directoryURL: tempDir)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let session = try SourceParserSession(
            zipData: zipData,
            storageRegistry: registry,
            httpTransport: MockHTTPTransport { spec in
                SourceHTTPResponseData(statusCode: 200, finalURL: spec.url, headers: [:], rawBody: Data(), decodedBody: "")
            },
            runtimeConfiguration: SourceJSRuntimeConfiguration(
                headlessWebViewAuthorizer: { _ in
                    promptCounter.increment()
                    return .allow
                },
                headlessWebViewExecutor: MockHeadlessWebViewExecutor { request, _ in
                    recordedStages.append(request.stage.rawValue)
                    switch request.stage {
                    case .search:
                        return .resolved(
                            value: .array([.object(["title": .string("WebView 搜索项"), "detailUrl": .string("/detail/99")])]),
                            finalURL: request.url
                        )
                    case .episodes:
                        XCTAssertTrue(request.scriptSource.contains("resolveEpisodes"))
                        XCTAssertEqual(request.scriptLabel, "headless/episodes.js")
                        return .resolved(
                            value: .array([.object(["title": .string("第01话"), "playPageUrl": .string("/play/99-1")])]),
                            finalURL: request.url
                        )
                    case .video:
                        XCTAssertEqual(request.arguments.objectValue?["playPageUrl"]?.stringValue, "https://example.com/play/99-1")
                        return .resolved(
                            value: .object(["url": .string("https://cdn.example.com/v.m3u8"), "headers": .object(["Referer": .string("https://example.com/")])]),
                            finalURL: request.url
                        )
                    }
                }
            )
        )

        let searchOutcome = try await session.search(keyword: "测试")
        guard case .results(let items) = searchOutcome, let first = items.first else {
            return XCTFail("Expected headless search result")
        }
        XCTAssertEqual(first.detailURL.absoluteString, "https://example.com/detail/99")

        let episodesOutcome = try await session.fetchEpisodes(detailURL: first.detailURL)
        guard case .catalog(let catalog) = episodesOutcome, let firstEp = catalog.allEpisodes.first else {
            return XCTFail("Expected headless episode catalog")
        }
        XCTAssertEqual(firstEp.playPageURL.absoluteString, "https://example.com/play/99-1")

        let videoOutcome = try await session.resolveVideo(playPageURL: firstEp.playPageURL)
        guard case .stream(let stream) = videoOutcome else {
            return XCTFail("Expected headless video stream")
        }
        XCTAssertEqual(stream.url.absoluteString, "https://cdn.example.com/v.m3u8")
        XCTAssertEqual(stream.headers["Referer"], "https://example.com/")

        // Prompted exactly once across all 3 stages; original JS post-handoff writes never ran.
        XCTAssertEqual(promptCounter.value, 1)
        XCTAssertEqual(recordedStages.items, ["search", "episodes", "video"])
        XCTAssertFalse(session.store.hasValue(forKey: "shouldNotExistAfterSearch"))
        XCTAssertFalse(session.store.hasValue(forKey: "shouldNotExistAfterSearch2"))
        XCTAssertFalse(session.store.hasValue(forKey: "shouldNotExistAfterEpisodes"))
        XCTAssertFalse(session.store.hasValue(forKey: "shouldNotExistAfterVideo"))
    }

    func testHeadlessWebViewParameterValidationRejectsInvalidCalls() async throws {
        let yaml = """
        name: "无头校验测试源"
        packageName: com.example.headless.validation
        versionName: "1.0.0"
        versionCode: 1
        compatibleParserVersion: "^1.0.1"
        developer: "Tester"
        features:
          search:
            supportsNativeSearch: true
            request:
              url: "https://example.com/search"
              keywordParam: q
          custom:
            function: runCustom
        """

        let script = """
        function parseSearch(ctx) {
            if (ctx.keyword === 'stage_mismatch') {
                bgm.requestHeadlessWebView({ stage: 'video', script: 'window.__bgmParser.resolveVideo("https://a.com/v.m3u8");' });
            }
            if (ctx.keyword === 'missing_script') {
                bgm.requestHeadlessWebView({ stage: 'search' });
            }
            if (ctx.keyword === 'bad_contract') {
                bgm.requestHeadlessWebView({ stage: 'search', script: 'window.__bgmParser.resolveSearch([]);', contract: { stage: 'video' } });
            }
            return [];
        }

        function runCustom() {
            bgm.requestHeadlessWebView({ stage: 'search', script: 'window.__bgmParser.resolveSearch([]);' });
        }
        """

        let zipData = try Self.makeZip(entries: [
            "manifest.yaml": Data(yaml.utf8),
            "script.js": Data(script.utf8),
        ])
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let registry = SourceStorageRegistry(directoryURL: tempDir)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let session = try SourceParserSession(
            zipData: zipData,
            storageRegistry: registry,
            httpTransport: MockHTTPTransport { spec in
                SourceHTTPResponseData(statusCode: 200, finalURL: spec.url, headers: [:], rawBody: Data(), decodedBody: "")
            }
        )

        for keyword in ["stage_mismatch", "missing_script", "bad_contract"] {
            do {
                _ = try await session.search(keyword: keyword)
                XCTFail("Expected invalidRequestConfiguration for \(keyword)")
            } catch SourceParserError.invalidRequestConfiguration {
                // expected
            }
        }

        do {
            _ = try await session.executeExtension(featureName: "custom")
            XCTFail("Expected invalidRequestConfiguration when invoked from custom extension")
        } catch SourceParserError.invalidRequestConfiguration {
            // expected
        }
    }

    #if canImport(UIKit) && canImport(WebKit)
    func testWKHeadlessWebViewExecutorSupportsNestedIframeCallback() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let registry = SourceStorageRegistry(directoryURL: tempDir)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = try registry.store(forPackageName: "com.example.headless.iframe")

        let nestedHTML = """
        <!doctype html>
        <html><body>
        <iframe srcdoc="<!doctype html><html><body><div id='stream' data-url='https://cdn.example.com/nested/ep1.m3u8'></div></body></html>"></iframe>
        </body></html>
        """

        let script = """
        if (!window.__bgmParser.isMainFrame) {
            var el = document.getElementById('stream');
            if (el) {
                window.__bgmParser.resolveVideo({ url: el.getAttribute('data-url') });
            }
        }
        """

        let request = SourceHeadlessWebViewRequest(
            packageName: "com.example.headless.iframe",
            sourceName: "Iframe Test",
            stage: .video,
            url: URL(string: "https://example.com/play/1")!,
            htmlString: nestedHTML,
            userAgent: BgmSourceParser.defaultUserAgent,
            scriptSource: script,
            forMainFrameOnly: false,
            timeoutInterval: 10.0
        )

        let executor = WKSourceHeadlessWebViewExecutor()
        let output = try await executor.execute(request, store: store)
        guard case .resolved(let value, _) = output else {
            return XCTFail("Expected .resolved output from nested iframe")
        }
        XCTAssertEqual(value.objectValue?["url"]?.stringValue, "https://cdn.example.com/nested/ep1.m3u8")
    }
    #endif

    func testEd25519DetachedSignatureAndUpdateVerification() throws {
        let publisherKey = Curve25519.Signing.PrivateKey()
        let attackerKey = Curve25519.Signing.PrivateKey()

        let v1 = try Self.makeSignedPackage(
            packageName: "com.example.signed",
            versionName: "1.0.0",
            versionCode: 1,
            privateKey: publisherKey
        )
        let v2Valid = try Self.makeSignedPackage(
            packageName: "com.example.signed",
            versionName: "1.1.0",
            versionCode: 2,
            privateKey: publisherKey
        )
        let v2WrongKey = try Self.makeSignedPackage(
            packageName: "com.example.signed",
            versionName: "1.1.0",
            versionCode: 2,
            privateKey: attackerKey
        )

        XCTAssertNoThrow(try SourceSignatureVerifier.verifyUpdate(from: v1, to: v2Valid))
        XCTAssertThrowsError(try SourceSignatureVerifier.verifyUpdate(from: v1, to: v1))
        XCTAssertThrowsError(try SourceSignatureVerifier.verifyUpdate(from: v1, to: v2WrongKey))
    }

    // MARK: - Test Helpers

    private static func makeDiagnosticRuntime(
        script: String,
        helper: String,
        directory: URL,
        onConsoleLog: (@Sendable (String, String) -> Void)? = nil
    ) throws -> SourceJSRuntime {
        let manifest = """
        name: "诊断测试源"
        packageName: com.example.diagnostics
        versionName: "1.0.0"
        versionCode: 1
        compatibleParserVersion: "^1.0.0"
        developer: "Tester"
        features:
          search:
            supportsNativeSearch: false
            request:
              url: "https://example.com/search"
              keywordParam: q
        """
        let package = try SourcePackage.load(fromZipData: makeZip(entries: [
            "manifest.yaml": Data(manifest.utf8),
            "script.js": Data(script.utf8),
            "helper.js": Data(helper.utf8),
        ]))
        return SourceJSRuntime(
            package: package,
            store: try SourceStorageRegistry(directoryURL: directory).store(forPackageName: package.manifest.packageName),
            httpTransport: MockHTTPTransport { _ in
                throw SourceParserError.networkFailure("Unexpected network request during diagnostics")
            },
            htmlBridgeFactory: SwiftSoupHTMLBridgeFactory(),
            configuration: SourceJSRuntimeConfiguration(onConsoleLog: onConsoleLog)
        )
    }

    private static func makeSignedPackage(
        packageName: String,
        versionName: String,
        versionCode: Int,
        privateKey: Curve25519.Signing.PrivateKey
    ) throws -> SourcePackage {
        let pubKeyB64 = privateKey.publicKey.rawRepresentation.base64EncodedString()
        let manifest = """
        name: "签名测试源"
        packageName: "\(packageName)"
        versionName: "\(versionName)"
        versionCode: \(versionCode)
        compatibleParserVersion: "^1.0.0"
        developer: "Signer"
        signature: "ed25519:\(pubKeyB64)"
        features:
          search:
            supportsNativeSearch: false
            request:
              url: "https://example.com/s"
              method: GET
              keywordParam: q
        """
        let manifestBytes = Data(manifest.utf8)
        let digest = SHA256.hash(data: manifestBytes).map { String(format: "%02x", $0) }.joined()
        let canonical = Data("manifest.yaml\t\(digest)\n".utf8)
        let signatureB64 = try privateKey.signature(for: canonical).base64EncodedString()

        let zip = try makeZip(entries: [
            "manifest.yaml": manifestBytes,
            "SIGNATURE": Data(signatureB64.utf8),
        ])
        return try SourcePackage.load(fromZipData: zip)
    }

    /// Minimal ZIP builder compressing entries with raw Deflate (`zlib`) for self-contained tests.
    private static func makeZip(entries: [String: Data]) throws -> Data {
        struct LocalRecord {
            let nameBytes: [UInt8]
            let crc: UInt32
            let compressed: Data
            let uncompressedSize: UInt32
            let localOffset: UInt32
        }

        var archive = Data()
        var records: [LocalRecord] = []

        for path in entries.keys.sorted() {
            let raw = entries[path]!
            let compressed = deflateRaw(raw)
            let crc = computeCRC(raw)
            let nameBytes = [UInt8](path.utf8)
            let localOffset = UInt32(archive.count)

            // Local file header
            appendUInt32LE(0x04034b50, to: &archive)
            appendUInt16LE(20, to: &archive)
            appendUInt16LE(0, to: &archive)
            appendUInt16LE(8, to: &archive) // deflate
            appendUInt16LE(0, to: &archive)
            appendUInt16LE(0, to: &archive)
            appendUInt32LE(crc, to: &archive)
            appendUInt32LE(UInt32(compressed.count), to: &archive)
            appendUInt32LE(UInt32(raw.count), to: &archive)
            appendUInt16LE(UInt16(nameBytes.count), to: &archive)
            appendUInt16LE(0, to: &archive)
            archive.append(contentsOf: nameBytes)
            archive.append(compressed)

            records.append(
                LocalRecord(
                    nameBytes: nameBytes,
                    crc: crc,
                    compressed: compressed,
                    uncompressedSize: UInt32(raw.count),
                    localOffset: localOffset
                )
            )
        }

        let centralStart = UInt32(archive.count)
        for rec in records {
            appendUInt32LE(0x02014b50, to: &archive)
            appendUInt16LE(20, to: &archive)
            appendUInt16LE(20, to: &archive)
            appendUInt16LE(0, to: &archive)
            appendUInt16LE(8, to: &archive)
            appendUInt16LE(0, to: &archive)
            appendUInt16LE(0, to: &archive)
            appendUInt32LE(rec.crc, to: &archive)
            appendUInt32LE(UInt32(rec.compressed.count), to: &archive)
            appendUInt32LE(rec.uncompressedSize, to: &archive)
            appendUInt16LE(UInt16(rec.nameBytes.count), to: &archive)
            appendUInt16LE(0, to: &archive)
            appendUInt16LE(0, to: &archive)
            appendUInt16LE(0, to: &archive)
            appendUInt16LE(0, to: &archive)
            appendUInt32LE(0, to: &archive)
            appendUInt32LE(rec.localOffset, to: &archive)
            archive.append(contentsOf: rec.nameBytes)
        }
        let centralSize = UInt32(archive.count) - centralStart

        // EOCD
        appendUInt32LE(0x06054b50, to: &archive)
        appendUInt16LE(0, to: &archive)
        appendUInt16LE(0, to: &archive)
        appendUInt16LE(UInt16(records.count), to: &archive)
        appendUInt16LE(UInt16(records.count), to: &archive)
        appendUInt32LE(centralSize, to: &archive)
        appendUInt32LE(centralStart, to: &archive)
        appendUInt16LE(0, to: &archive)
        return archive
    }

    private static func deflateRaw(_ data: Data) -> Data {
        var stream = z_stream()
        _ = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            -MAX_WBITS,
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        defer { deflateEnd(&stream) }

        var out = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let input = [UInt8](data)
        input.withUnsafeBufferPointer { inPtr in
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: inPtr.baseAddress)
            stream.avail_in = uInt(input.count)
            repeat {
                chunk.withUnsafeMutableBufferPointer { outPtr in
                    stream.next_out = outPtr.baseAddress
                    stream.avail_out = uInt(outPtr.count)
                    _ = zlib.deflate(&stream, Z_FINISH)
                }
                let have = chunk.count - Int(stream.avail_out)
                if have > 0 { out.append(chunk, count: have) }
            } while stream.avail_out == 0
        }
        return out
    }

    private static func computeCRC(_ data: Data) -> UInt32 {
        let initial = zlib.crc32(0, nil, 0)
        return data.withUnsafeBytes { buf in
            guard let base = buf.bindMemory(to: Bytef.self).baseAddress else { return UInt32(initial) }
            return UInt32(truncatingIfNeeded: zlib.crc32(initial, base, uInt(data.count)))
        }
    }

    private static func appendUInt16LE(_ val: UInt16, to data: inout Data) {
        data.append(UInt8(val & 0xFF))
        data.append(UInt8((val >> 8) & 0xFF))
    }

    private static func appendUInt32LE(_ val: UInt32, to data: inout Data) {
        data.append(UInt8(val & 0xFF))
        data.append(UInt8((val >> 8) & 0xFF))
        data.append(UInt8((val >> 16) & 0xFF))
        data.append(UInt8((val >> 24) & 0xFF))
    }
}

// MARK: - Mock Transport

private final class ConsoleLogRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedEntries: [(level: String, message: String)] = []

    var entries: [(level: String, message: String)] {
        lock.lock()
        defer { lock.unlock() }
        return recordedEntries
    }

    func append(level: String, message: String) {
        lock.lock()
        defer { lock.unlock() }
        recordedEntries.append((level, message))
    }
}

private struct MockHTTPTransport: SourceHTTPTransport {
    let handler: @Sendable (SourceHTTPRequestSpec) throws -> SourceHTTPResponseData

    func send(_ spec: SourceHTTPRequestSpec) throws -> SourceHTTPResponseData {
        try handler(spec)
    }
}

private struct MockHeadlessWebViewExecutor: SourceHeadlessWebViewExecutor {
    let handler: @Sendable (SourceHeadlessWebViewRequest, SourcePersistentStore) async throws -> SourceHeadlessWebViewOutput

    func execute(
        _ request: SourceHeadlessWebViewRequest,
        store: SourcePersistentStore
    ) async throws -> SourceHeadlessWebViewOutput {
        try await handler(request, store)
    }
}

private final class ThreadSafeCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}

private final class ThreadSafeStringList: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []

    var items: [String] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }

    func append(_ value: String) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }
}
