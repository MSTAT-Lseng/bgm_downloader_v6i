import Foundation

/// Per-execution HTML DOM handle table exposed to JavaScript scripts.
/// Keeping nodes inside a short-lived handle table avoids Objective-C / `JSContext` reference cycles
/// and releases all parsed DOM trees immediately after a script call completes.
public protocol SourceHTMLBridgeSession: AnyObject {
    func parseDocument(html: String, baseURI: String, asFragment: Bool) throws -> Int
    func select(handle: Int, cssQuery: String) throws -> [Int]
    func selectFirst(handle: Int, cssQuery: String) throws -> Int?
    func text(handle: Int, ownOnly: Bool) throws -> String
    func innerHTML(handle: Int) throws -> String
    func outerHTML(handle: Int) throws -> String
    func data(handle: Int) throws -> String
    func attribute(handle: Int, key: String) throws -> String
    func hasAttribute(handle: Int, key: String) throws -> Bool
    func absoluteURL(handle: Int, attributeKey: String) throws -> String
    func tagName(handle: Int) throws -> String
    func id(handle: Int) throws -> String
    func hasClass(handle: Int, className: String) throws -> Bool
    func parent(handle: Int) throws -> Int?
    func children(handle: Int) throws -> [Int]
    func nextSibling(handle: Int) throws -> Int?
    func previousSibling(handle: Int) throws -> Int?
}

/// Factory creating fresh `SourceHTMLBridgeSession` instances for each JavaScript execution.
public protocol SourceHTMLBridgeFactory: Sendable {
    func makeSession() -> SourceHTMLBridgeSession
}
