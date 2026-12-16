import Foundation
import SwiftSoup

/// Default `SwiftSoup`-backed HTML DOM parser providing full CSS selector support to JavaScript modules.
public struct SwiftSoupHTMLBridgeFactory: SourceHTMLBridgeFactory {
    public init() {}

    public func makeSession() -> SourceHTMLBridgeSession {
        SwiftSoupHTMLBridgeSession()
    }
}

final class SwiftSoupHTMLBridgeSession: SourceHTMLBridgeSession {
    private struct StoredElement {
        let element: Element
        let baseURI: String
    }

    private var nodes: [Int: StoredElement] = [:]
    private var nextHandle: Int = 1

    private func register(_ element: Element, baseURI: String) -> Int {
        let handle = nextHandle
        nextHandle += 1
        nodes[handle] = StoredElement(element: element, baseURI: baseURI)
        return handle
    }

    private func lookup(_ handle: Int) throws -> StoredElement {
        guard let stored = nodes[handle] else {
            throw SourceParserError.scriptExecutionFailed(
                function: "html",
                message: "Invalid or expired HTML element handle \(handle)."
            )
        }
        return stored
    }

    func parseDocument(html: String, baseURI: String, asFragment: Bool) throws -> Int {
        let doc: Document
        if asFragment {
            doc = try SwiftSoup.parseBodyFragment(html, baseURI)
        } else {
            doc = try SwiftSoup.parse(html, baseURI)
        }
        return register(doc, baseURI: baseURI)
    }

    func select(handle: Int, cssQuery: String) throws -> [Int] {
        let stored = try lookup(handle)
        let matched: [Element] = try stored.element.select(cssQuery).array()
        return matched.map { register($0, baseURI: stored.baseURI) }
    }

    func selectFirst(handle: Int, cssQuery: String) throws -> Int? {
        let stored = try lookup(handle)
        let matched: [Element] = try stored.element.select(cssQuery).array()
        guard let first = matched.first else { return nil }
        return register(first, baseURI: stored.baseURI)
    }

    func text(handle: Int, ownOnly: Bool) throws -> String {
        let stored = try lookup(handle)
        if ownOnly {
            return stored.element.ownText()
        }
        return try stored.element.text()
    }

    func innerHTML(handle: Int) throws -> String {
        let stored = try lookup(handle)
        return try stored.element.html()
    }

    func outerHTML(handle: Int) throws -> String {
        let stored = try lookup(handle)
        return try stored.element.outerHtml()
    }

    func data(handle: Int) throws -> String {
        let stored = try lookup(handle)
        return stored.element.data()
    }

    func attribute(handle: Int, key: String) throws -> String {
        let stored = try lookup(handle)
        return try stored.element.attr(key)
    }

    func hasAttribute(handle: Int, key: String) throws -> Bool {
        let stored = try lookup(handle)
        return stored.element.hasAttr(key)
    }

    func absoluteURL(handle: Int, attributeKey: String) throws -> String {
        let stored = try lookup(handle)
        let resolved = try stored.element.absUrl(attributeKey)
        if !resolved.isEmpty {
            return resolved
        }
        // Fallback for non-ASCII paths (e.g. raw Chinese characters in href) that strict URI parsers skip.
        let rawAttr = try stored.element.attr(attributeKey)
        guard !rawAttr.isEmpty else { return "" }
        let baseURL = SourceURLResolver.resolve(stored.baseURI, baseURL: nil)
        return SourceURLResolver.resolve(rawAttr, baseURL: baseURL)?.absoluteString ?? ""
    }

    func tagName(handle: Int) throws -> String {
        let stored = try lookup(handle)
        return stored.element.tagName()
    }

    func id(handle: Int) throws -> String {
        let stored = try lookup(handle)
        return stored.element.id()
    }

    func hasClass(handle: Int, className: String) throws -> Bool {
        let stored = try lookup(handle)
        return stored.element.hasClass(className)
    }

    func parent(handle: Int) throws -> Int? {
        let stored = try lookup(handle)
        guard let parentElement = stored.element.parent() else { return nil }
        return register(parentElement, baseURI: stored.baseURI)
    }

    func children(handle: Int) throws -> [Int] {
        let stored = try lookup(handle)
        let list: [Element] = stored.element.children().array()
        return list.map { register($0, baseURI: stored.baseURI) }
    }

    func nextSibling(handle: Int) throws -> Int? {
        let stored = try lookup(handle)
        guard let sibling = try stored.element.nextElementSibling() else { return nil }
        return register(sibling, baseURI: stored.baseURI)
    }

    func previousSibling(handle: Int) throws -> Int? {
        let stored = try lookup(handle)
        guard let sibling = try stored.element.previousElementSibling() else { return nil }
        return register(sibling, baseURI: stored.baseURI)
    }
}
