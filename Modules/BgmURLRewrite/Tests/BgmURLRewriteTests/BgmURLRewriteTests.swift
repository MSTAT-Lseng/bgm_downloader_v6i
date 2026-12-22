import Foundation
import XCTest
@testable import BgmURLRewrite

final class BgmURLRewriteTests: XCTestCase {
    private func makeTempStore(
        builtInRules: [URLRewriteBuiltInRule] = [],
        fileURL: URL? = nil
    ) -> (store: URLRewriteStore, url: URL) {
        let targetURL = fileURL ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("bgm-url-rewrite-\(UUID().uuidString)/rules.json")
        let store = URLRewriteStore(fileURL: targetURL, builtInRules: builtInRules)
        return (store, targetURL)
    }

    func testFirstMatchWins() throws {
        let (store, _) = makeTempStore()
        try store.addRule(
            name: "second",
            originalURLPattern: "^https://example\\.com/",
            replacementURL: "https://second.example.com/",
            version: 1
        )
        try store.addRule(
            name: "first",
            originalURLPattern: "^https://example\\.com/",
            replacementURL: "https://first.example.com/",
            version: 1
        )

        let output = store.rewrittenURL(for: URL(string: "https://example.com/a")!)
        XCTAssertEqual(output.absoluteString, "https://first.example.com/a")
    }

    func testCaptureGroupReplacesOnlyFirstMatch() throws {
        let (store, _) = makeTempStore()
        try store.addRule(
            name: "capture",
            originalURLPattern: "foo=([0-9]+)",
            replacementURL: "bar=$1",
            version: 1
        )

        let output = store.rewrittenURL(for: URL(string: "https://example.com/?foo=1&foo=2")!)
        XCTAssertEqual(output.absoluteString, "https://example.com/?bar=1&foo=2")
    }

    func testEmptyReplacementSkippedAndNextRuleMatches() throws {
        let (store, _) = makeTempStore()
        try store.addRule(
            name: "fallback",
            originalURLPattern: "^https://example\\.com/",
            replacementURL: "https://fallback.example.com/",
            version: 1
        )
        try store.addRule(
            name: "empty",
            originalURLPattern: "^https://example\\.com/",
            replacementURL: "",
            version: 1
        )

        let output = store.rewrittenURL(for: URL(string: "https://example.com/path")!)
        XCTAssertEqual(output.absoluteString, "https://fallback.example.com/path")
    }

    func testInvalidResultReturnsOriginalURL() throws {
        let (store, _) = makeTempStore()
        try store.addRule(
            name: "bad-output",
            originalURLPattern: "^https://example\\.com/.*",
            replacementURL: "not a valid url with spaces",
            version: 1
        )

        let original = URL(string: "https://example.com/ok")!
        XCTAssertEqual(store.rewrittenURL(for: original), original)
    }

    func testAddInsertsAtTopAndDuplicateNameThrows() throws {
        let (store, _) = makeTempStore()
        try store.addRule(name: "one", originalURLPattern: "a", replacementURL: "https://a.example", version: 1)
        try store.addRule(name: "two", originalURLPattern: "b", replacementURL: "https://b.example", version: 1)
        XCTAssertEqual(store.listRules().map(\.name), ["two", "one"])

        XCTAssertThrowsError(
            try store.addRule(name: "one", originalURLPattern: "c", replacementURL: "https://c.example", version: 1)
        ) { error in
            XCTAssertEqual(error as? URLRewriteStoreError, .duplicateName("one"))
        }
    }

    func testBuiltInRuleProtectionAndReplacementEdit() throws {
        let builtIn = URLRewriteBuiltInRule(
            name: "builtin",
            originalURLPattern: "^https://old\\.example/",
            replacementURL: "https://new.example/",
            version: 1
        )
        let (store, _) = makeTempStore(builtInRules: [builtIn])
        let rule = try XCTUnwrap(store.listRules().first)

        XCTAssertThrowsError(try store.deleteRule(id: rule.id)) { error in
            XCTAssertEqual(error as? URLRewriteStoreError, .builtInRuleNotDeletable)
        }
        XCTAssertThrowsError(
            try store.updateRule(
                id: rule.id,
                name: "renamed",
                originalURLPattern: rule.originalURLPattern,
                replacementURL: rule.replacementURL,
                version: rule.version
            )
        ) { error in
            XCTAssertEqual(error as? URLRewriteStoreError, .builtInRuleFieldLocked)
        }

        try store.updateRule(
            id: rule.id,
            name: rule.name,
            originalURLPattern: rule.originalURLPattern,
            replacementURL: "",
            version: rule.version
        )
        XCTAssertEqual(store.listRules().first?.replacementURL, "")
    }

    func testBuiltInSyncAddsAtTopOverwritesNewerAndRemovesMissing() throws {
        let v1 = [
            URLRewriteBuiltInRule(name: "keep", originalURLPattern: "keep1", replacementURL: "https://k1.example", version: 1),
            URLRewriteBuiltInRule(name: "remove", originalURLPattern: "rem", replacementURL: "https://r.example", version: 1),
        ]
        let (store, url) = makeTempStore(builtInRules: v1)
        XCTAssertEqual(store.listRules().map(\.name), ["keep", "remove"])

        let v2 = [
            URLRewriteBuiltInRule(name: "added", originalURLPattern: "add", replacementURL: "https://a.example", version: 1),
            URLRewriteBuiltInRule(name: "keep", originalURLPattern: "keep2", replacementURL: "https://k2.example", version: 2),
        ]
        let reloaded = URLRewriteStore(fileURL: url, builtInRules: v2)
        let rules = reloaded.listRules()
        XCTAssertEqual(rules.map(\.name), ["added", "keep"])
        XCTAssertEqual(rules[1].originalURLPattern, "keep2")
        XCTAssertEqual(rules[1].replacementURL, "https://k2.example")
        XCTAssertEqual(rules[1].version, 2)
    }

    func testImportRulesRules() throws {
        let builtIn = URLRewriteBuiltInRule(
            name: "builtin",
            originalURLPattern: "^https://b\\.example/",
            replacementURL: "https://b2.example/",
            version: 1
        )
        let (store, _) = makeTempStore(builtInRules: [builtIn])
        try store.addRule(name: "user-update", originalURLPattern: "old", replacementURL: "https://old.example", version: 2)
        try store.addRule(name: "user-skip", originalURLPattern: "keep", replacementURL: "https://keep.example", version: 5)

        let summary = try store.importRules([
            URLRewriteRule(name: "brand-new", originalURLPattern: "new", replacementURL: "https://new.example", version: 1),
            URLRewriteRule(name: "user-update", originalURLPattern: "newer", replacementURL: "https://newer.example", version: 3),
            URLRewriteRule(name: "user-skip", originalURLPattern: "older", replacementURL: "https://older.example", version: 4),
            URLRewriteRule(name: "builtin", originalURLPattern: "hack", replacementURL: "https://hack.example", version: 99),
        ])

        XCTAssertEqual(summary, URLRewriteImportSummary(inserted: 1, updated: 1, skipped: 2, invalid: 0))
        let byName = Dictionary(uniqueKeysWithValues: store.listRules().map { ($0.name, $0) })
        XCTAssertEqual(byName["brand-new"]?.isBuiltIn, false)
        XCTAssertEqual(byName["user-update"]?.version, 3)
        XCTAssertEqual(byName["user-update"]?.originalURLPattern, "newer")
        XCTAssertEqual(byName["user-skip"]?.version, 5)
        XCTAssertEqual(byName["builtin"]?.version, 1)
    }
}
