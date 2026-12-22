import BgmCore
import CoreFoundation
import Foundation

/// Low-level HTTP request specification executed by `SourceHTTPTransport`.
public struct SourceHTTPRequestSpec: Equatable, Sendable {
    public let url: URL
    public let method: String
    public let headers: [String: String]
    public let body: Data?
    public let preferredEncoding: String?
    public let timeoutInterval: TimeInterval
    public let followRedirects: Bool

    public init(
        url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        preferredEncoding: String? = nil,
        timeoutInterval: TimeInterval = 20.0,
        followRedirects: Bool = true
    ) {
        self.url = url
        self.method = method.uppercased()
        self.headers = headers
        self.body = body
        self.preferredEncoding = preferredEncoding
        self.timeoutInterval = timeoutInterval
        self.followRedirects = followRedirects
    }
}

/// Low-level HTTP response returned by `SourceHTTPTransport`.
public struct SourceHTTPResponseData: Equatable, Sendable {
    public let statusCode: Int
    public let finalURL: URL
    public let headers: [String: String]
    public let rawBody: Data
    public let decodedBody: String

    public init(
        statusCode: Int,
        finalURL: URL,
        headers: [String: String],
        rawBody: Data,
        decodedBody: String
    ) {
        self.statusCode = statusCode
        self.finalURL = finalURL
        self.headers = headers
        self.rawBody = rawBody
        self.decodedBody = decodedBody
    }
}

/// Pluggable HTTP execution transport used for initial page fetches and JavaScript `http.*` calls.
/// Implementations are invoked on a background worker queue and never on the main thread.
public protocol SourceHTTPTransport: Sendable {
    func send(_ spec: SourceHTTPRequestSpec) throws -> SourceHTTPResponseData
}

/// Default `URLSession`-backed HTTP transport using an ephemeral configuration so cookies
/// are managed exclusively per module via `SourcePersistentStore`.
public final class URLSessionSourceHTTPTransport: SourceHTTPTransport, @unchecked Sendable {
    private final class RedirectDelegate: NSObject, URLSessionTaskDelegate {
        let allowRedirects: Bool

        init(allowRedirects: Bool) {
            self.allowRedirects = allowRedirects
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(allowRedirects ? request : nil)
        }
    }

    private let followingSession: URLSession
    private let nonFollowingSession: URLSession

    public init(configuration: URLSessionConfiguration? = nil) {
        let baseConfig: URLSessionConfiguration
        if let configuration {
            baseConfig = (configuration.copy() as? URLSessionConfiguration) ?? .ephemeral
        } else {
            baseConfig = .ephemeral
        }
        baseConfig.httpShouldSetCookies = false
        baseConfig.httpCookieAcceptPolicy = .never
        baseConfig.requestCachePolicy = .reloadIgnoringLocalCacheData

        let noRedirectConfig = (baseConfig.copy() as? URLSessionConfiguration) ?? .ephemeral
        noRedirectConfig.httpShouldSetCookies = false
        noRedirectConfig.httpCookieAcceptPolicy = .never
        noRedirectConfig.requestCachePolicy = .reloadIgnoringLocalCacheData

        self.followingSession = URLSession(
            configuration: baseConfig,
            delegate: RedirectDelegate(allowRedirects: true),
            delegateQueue: nil
        )
        self.nonFollowingSession = URLSession(
            configuration: noRedirectConfig,
            delegate: RedirectDelegate(allowRedirects: false),
            delegateQueue: nil
        )
    }

    public func send(_ spec: SourceHTTPRequestSpec) throws -> SourceHTTPResponseData {
        BgmSourceParser.logger.v("HTTP \(spec.method) \(spec.url.absoluteString)")
        var request = URLRequest(url: URLRewriteCenter.rewrite(spec.url), timeoutInterval: spec.timeoutInterval)
        request.httpMethod = spec.method
        request.httpBody = spec.body
        for (key, value) in spec.headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        let session = spec.followRedirects ? followingSession : nonFollowingSession
        let semaphore = DispatchSemaphore(value: 0)

        var responseData: Data?
        var urlResponse: URLResponse?
        var transportError: Error?

        let task = session.dataTask(with: request) { data, response, error in
            responseData = data
            urlResponse = response
            transportError = error
            semaphore.signal()
        }
        task.resume()
        semaphore.wait()

        if let transportError {
            BgmSourceParser.logger.e("HTTP \(spec.method) \(spec.url.absoluteString) failed", error: transportError)
            throw SourceParserError.networkFailure(transportError.localizedDescription)
        }
        guard let httpResponse = urlResponse as? HTTPURLResponse else {
            BgmSourceParser.logger.e("HTTP \(spec.method) \(spec.url.absoluteString) returned non-HTTP response")
            throw SourceParserError.networkFailure("Received non-HTTP response for '\(spec.url.absoluteString)'.")
        }

        let rawBytes = responseData ?? Data()
        let finalURL = httpResponse.url ?? spec.url

        if httpResponse.statusCode >= 400 {
            BgmSourceParser.logger.w("HTTP \(spec.method) \(finalURL.absoluteString) -> \(httpResponse.statusCode) (\(rawBytes.count) bytes)")
        } else {
            BgmSourceParser.logger.v("HTTP \(spec.method) \(finalURL.absoluteString) -> \(httpResponse.statusCode) (\(rawBytes.count) bytes)")
        }

        var headers: [String: String] = [:]
        for (rawKey, rawVal) in httpResponse.allHeaderFields {
            headers[String(describing: rawKey)] = String(describing: rawVal)
        }

        let contentType = headers.first { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame }?.value
        let text = SourceCharsetDecoder.decode(
            rawBytes,
            preferredCharset: spec.preferredEncoding,
            contentTypeHeader: contentType
        )

        return SourceHTTPResponseData(
            statusCode: httpResponse.statusCode,
            finalURL: finalURL,
            headers: headers,
            rawBody: rawBytes,
            decodedBody: text
        )
    }
}

/// Decodes raw HTTP response bytes using an explicit charset name, HTTP `Content-Type` header charset,
/// UTF-8, GB18030 (covering GBK/GB2312), or ISO-8859-1 fallback.
public enum SourceCharsetDecoder {
    public static func decode(
        _ data: Data,
        preferredCharset: String? = nil,
        contentTypeHeader: String? = nil
    ) -> String {
        if data.isEmpty { return "" }

        if let preferredCharset,
           let encoding = stringEncoding(forIANACharset: preferredCharset),
           let decoded = String(data: data, encoding: encoding) {
            return decoded
        }

        if let headerCharset = extractCharset(fromContentType: contentTypeHeader),
           let encoding = stringEncoding(forIANACharset: headerCharset),
           let decoded = String(data: data, encoding: encoding) {
            return decoded
        }

        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }

        if let gbEncoding = stringEncoding(forIANACharset: "gb18030"),
           let gbText = String(data: data, encoding: gbEncoding) {
            return gbText
        }

        return String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
    }

    public static func stringEncoding(forIANACharset rawName: String) -> String.Encoding? {
        let cleaned = rawName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            .lowercased()
        guard !cleaned.isEmpty else { return nil }

        switch cleaned {
        case "utf-8", "utf8":
            return .utf8
        case "ascii", "us-ascii":
            return .ascii
        case "iso-8859-1", "latin1", "iso_8859-1":
            return .isoLatin1
        case "shift_jis", "shift-jis", "sjis":
            return .shiftJIS
        case "euc-jp":
            return .japaneseEUC
        default:
            let normalizedName = (cleaned == "gbk" || cleaned == "gb2312") ? "gb18030" : cleaned
            let cfEncoding = CFStringConvertIANACharSetNameToEncoding(normalizedName as CFString)
            guard cfEncoding != kCFStringEncodingInvalidId else { return nil }
            let nsEncoding = CFStringConvertEncodingToNSStringEncoding(cfEncoding)
            return String.Encoding(rawValue: nsEncoding)
        }
    }

    private static func extractCharset(fromContentType header: String?) -> String? {
        guard let header else { return nil }
        for part in header.split(separator: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased().hasPrefix("charset=") {
                let value = String(trimmed.dropFirst("charset=".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if !value.isEmpty {
                    return value
                }
            }
        }
        return nil
    }
}
