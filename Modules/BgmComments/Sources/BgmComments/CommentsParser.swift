import Foundation

/// Paginated comment list together with its subject title.
public struct CommentPage: Sendable, Equatable {
    public let subjectTitle: String
    public let comments: [BangumiComment]
    public let pageInfo: CommentPageInfo

    public init(subjectTitle: String, comments: [BangumiComment], pageInfo: CommentPageInfo) {
        self.subjectTitle = subjectTitle
        self.comments = comments
        self.pageInfo = pageInfo
    }
}

/// Pure HTML parser for the Bangumi subject comments page.
///
/// Mirrors the reference Python scraper and performs no network access.
public enum CommentsParser {

    // MARK: - Public API

    /// Parses raw HTML for a single comments page.
    /// - Parameters:
    ///   - rawHTML: UTF-8 decoded page source.
    ///   - subjectID: Numeric subject identifier used to fill each comment.
    ///   - baseURL: Site root used to absolutize user profile links.
    ///   - page: One-based page number represented by `rawHTML`.
    ///   - now: Reference date used to resolve relative timestamps.
    /// - Returns: Parsed comments and pagination info.
    public static func parse(
        _ rawHTML: String,
        subjectID: Int,
        baseURL: String = "https://bgm.tv",
        page: Int = 1,
        now: Date = Date()
    ) -> CommentPage {
        let subjectTitle = parseSubjectTitle(rawHTML)
        let likesData = parseLikesData(rawHTML)
        let pageInfo = parsePageInfo(rawHTML, fallbackPage: page)
        let blocks = divBlocks(in: rawHTML) { attributes in
            hasClass(attributes, "item") && attributes.range(of: "data-item-user") != nil
        }
        var comments: [BangumiComment] = []
        comments.reserveCapacity(blocks.count)
        for block in blocks {
            if let comment = parseComment(
                block,
                subjectID: subjectID,
                subjectTitle: subjectTitle,
                baseURL: baseURL,
                page: page,
                now: now,
                likesData: likesData
            ) {
                comments.append(comment)
            }
        }
        return CommentPage(subjectTitle: subjectTitle, comments: comments, pageInfo: pageInfo)
    }

    /// Parses a timestamp string found in a `small.grey` element.
    /// - Returns: An ISO-8601 local date string, or `nil` when the format is unknown.
    public static func parseTimestamp(_ raw: String, now: Date = Date()) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }

        let absolute = regex(
            #"^(\d{4})-(\d{1,2})-(\d{1,2})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?$"#,
            in: text
        )
        if let match = absolute.first {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone.current
            var components = DateComponents()
            components.calendar = calendar
            components.timeZone = TimeZone.current
            components.year = int(at: 1, in: match, text: text)
            components.month = int(at: 2, in: match, text: text)
            components.day = int(at: 3, in: match, text: text)
            components.hour = int(at: 4, in: match, text: text)
            components.minute = int(at: 5, in: match, text: text)
            components.second = int(at: 6, in: match, text: text) ?? 0
            if let date = calendar.date(from: components) {
                return isoString(date)
            }
        }

        if text.lowercased() == "just now" || text == "刚刚" {
            return isoString(now)
        }

        let relative = #"(?:(\d+)\s*d\s*)?(?:(\d+)\s*h\s*)?(?:(\d+)\s*m\s*)?(?:(\d+)\s*s)?\s*ago"#
        if let match = regex(relative, in: text).first {
            let days = int(at: 1, in: match, text: text) ?? 0
            let hours = int(at: 2, in: match, text: text) ?? 0
            let minutes = int(at: 3, in: match, text: text) ?? 0
            let seconds = int(at: 4, in: match, text: text) ?? 0
            let total = TimeInterval(days * 86_400 + hours * 3_600 + minutes * 60 + seconds)
            return isoString(now.addingTimeInterval(-total))
        }
        return nil
    }

    // MARK: - Comment block parsing

    private static func parseComment(
        _ block: HTMLBlock,
        subjectID: Int,
        subjectTitle: String,
        baseURL: String,
        page: Int,
        now: Date,
        likesData: [String: Any]?
    ) -> BangumiComment? {
        let rawUserID = attributeValue("data-item-user", in: block.attributes)
        let userID: Int? = rawUserID.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }

        // Only the `a.l` link carries the nickname; skip avatar/profile icons.
        // Attributes appear in any order, so assert the class via lookahead.
        guard let userLink = regex(#"<a\b(?=[^>]*\bclass\s*=\s*["'][^"']*\bl\b[^"']*["'])[^>]*href\s*=\s*["'](/user/[^"']+)["'][^>]*>(.*?)</a>"#,
                                   in: block.body,
                                   options: [.dotMatchesLineSeparators]).first else {
            return nil
        }
        let userPath = decoded(at: 1, in: userLink, text: block.body)
        var userURL = ""
        if !userPath.isEmpty {
            let root = baseURL.trimmingCharacters(in: .init(charactersIn: "/"))
            userURL = root + "/" + userPath.trimmingCharacters(in: .init(charactersIn: "/"))
        }
        let username = stripTags(decoded(at: 2, in: userLink, text: block.body))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty else { return nil }

        var rating: Int?
        if let starMatch = regex(#"starlight[^>]*?\bstars(\d+)"#, in: block.body).first,
           let value = int(at: 1, in: starMatch, text: block.body) {
            rating = value
        }

        var status: String?
        var timeRaw = ""
        for small in regex(#"<small\b[^>]*\bclass\s*=\s*["'][^"']*\bgrey\b[^"']*["'][^>]*>(.*?)</small>"#,
                           in: block.body,
                           options: [.dotMatchesLineSeparators]) {
            let text = stripTags(decoded(at: 1, in: small, text: block.body))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("@") {
                if timeRaw.isEmpty {
                    timeRaw = String(text.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } else if !text.isEmpty && status == nil {
                status = text
            }
        }

        var bodyText = ""
        if let paragraph = regex(#"<p\b[^>]*\bclass\s*=\s*["'][^"']*\bcomment\b[^"']*["'][^>]*>(.*?)</p>"#,
                                 in: block.body,
                                 options: [.dotMatchesLineSeparators]).first {
            bodyText = stripTags(decoded(at: 1, in: paragraph, text: block.body))
        }
        bodyText = normalizeText(bodyText)

        var commentID: Int?
        if let idMatch = regex(#"likes_grid_(\d+)"#, in: block.body).first {
            commentID = int(at: 1, in: idMatch, text: block.body)
        }

        var likeCount = 0
        var emojis: [String] = []
        if let id = commentID, let likesData,
           let entry = likesData[String(id)] {
            let groups = likesGroups(from: entry)
            var unique = Set<String>()
            for group in groups {
                likeCount += group.total
                if !group.emoji.isEmpty { unique.insert(group.emoji) }
            }
            emojis = unique.sorted()
        } else {
            for num in regex(#"<span\b[^>]*\bclass\s*=\s*["'][^"']*\bnum\b[^"']*["'][^>]*>(.*?)</span>"#,
                             in: block.body,
                             options: [.dotMatchesLineSeparators]) {
                let text = stripTags(decoded(at: 1, in: num, text: block.body))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                likeCount += Int(text) ?? 0
            }
        }

        return BangumiComment(
            commentID: commentID,
            subjectID: subjectID,
            subjectTitle: subjectTitle,
            username: username,
            userID: userID,
            userURL: userURL,
            rating: rating,
            interestStatus: status,
            postedAt: parseTimestamp(cleanTime(timeRaw), now: now),
            postedAtRaw: timeRaw,
            text: bodyText,
            likes: likeCount,
            likeEmojis: emojis,
            page: page
        )
    }

    /// The site occasionally breaks a relative timestamp across text nodes,
    /// producing strings such as "2h 54m  ago". Collapse redundant whitespace.
    private static func cleanTime(_ raw: String) -> String {
        var result = raw
        while let range = result.range(of: "  ") {
            result.replaceSubrange(range, with: " ")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Likes data

    private struct LikeGroup {
        let total: Int
        let emoji: String
    }

    private static func parseLikesData(_ html: String) -> [String: Any]? {
        // Non-greedy up to the first `};` that closes the JS object literal.
        guard let match = regex(#"var\s+data_likes_list\s*=\s*(\{.*?\})\s*;"#,
                                in: html,
                                options: [.dotMatchesLineSeparators]).first else {
            return nil
        }
        let json = decoded(at: 1, in: match, text: html)
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            return nil
        }
        return dict
    }

    private static func likesGroups(from entry: Any) -> [LikeGroup] {
        let objects: [Any]
        if let dict = entry as? [String: Any] {
            objects = Array(dict.values)
        } else if let array = entry as? [Any] {
            objects = array
        } else {
            return []
        }
        return objects.compactMap { value in
            guard let object = value as? [String: Any] else { return nil }
            let total = (object["total"] as? NSNumber)?.intValue ?? 0
            let emoji = object["emoji"] as? String ?? ""
            return LikeGroup(total: total, emoji: emoji)
        }
    }

    // MARK: - Pagination & title

    private static func parsePageInfo(_ html: String, fallbackPage: Int) -> CommentPageInfo {
        if let edge = regex(#"<span\b[^>]*\bclass\s*=\s*["'][^"']*\bp_edge\b[^"']*["'][^>]*>(.*?)</span>"#,
                            in: html,
                            options: [.dotMatchesLineSeparators]).first {
            let text = stripTags(decoded(at: 1, in: edge, text: html))
            if let pair = regex(#"\(\s*(\d+)\s*/\s*(\d+)\s*\)"#, in: text).first,
               let current = int(at: 1, in: pair, text: text),
               let total = int(at: 2, in: pair, text: text) {
                return CommentPageInfo(page: current, totalPages: max(1, total))
            }
        }
        var maxPage = 1
        for link in regex(#"[?&]page=(\d+)"#, in: html) {
            if let value = int(at: 1, in: link, text: html) {
                maxPage = max(maxPage, value)
            }
        }
        return CommentPageInfo(page: fallbackPage, totalPages: max(1, maxPage))
    }

    private static func parseSubjectTitle(_ html: String) -> String {
        if let h1 = regex(#"<h1\b[^>]*\bclass\s*=\s*["'][^"']*\bnameSingle\b[^"']*["'][^>]*>(.*?)</h1>"#,
                          in: html,
                          options: [.dotMatchesLineSeparators]).first {
            let inner = decoded(at: 1, in: h1, text: html)
            if let anchor = regex(#"<a\b[^>]*>(.*?)</a>"#, in: inner,
                                  options: [.dotMatchesLineSeparators]).first {
                let title = stripTags(decoded(at: 1, in: anchor, text: inner))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty { return title }
            }
            let title = stripTags(inner).trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { return title }
        }
        return ""
    }

    // MARK: - Generic HTML helpers

    private struct HTMLBlock {
        let attributes: String
        let body: String
    }

    /// Extracts top-level `<div>` blocks whose opening tag satisfies `predicate`.
    private static func divBlocks(in html: String, matching predicate: (String) -> Bool) -> [HTMLBlock] {
        var blocks: [HTMLBlock] = []
        guard let tagRegex = try? NSRegularExpression(pattern: "<(/?)div\\b([^>]*)>",
                                                       options: .caseInsensitive) else {
            return blocks
        }
        let ns = html as NSString
        let matches = tagRegex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        var depth = 0
        var openStart: Int?
        var openEnd = 0
        var openAttributes = ""
        var openDepth = 0

        for match in matches {
            let isClose = ns.substring(with: match.range(at: 1)).lowercased() == "/"
            let attributes = ns.substring(with: match.range(at: 2))
            if isClose {
                // `openDepth` was recorded before the opening tag incremented
                // depth, so the matching close arrives with depth == openDepth + 1.
                if openStart != nil, depth == openDepth + 1 {
                    let bodyRange = NSRange(location: openEnd, length: match.range.location - openEnd)
                    let body = bodyRange.length >= 0 ? ns.substring(with: bodyRange) : ""
                    blocks.append(HTMLBlock(attributes: openAttributes, body: body))
                    openStart = nil
                }
                depth -= 1
                if depth < 0 { depth = 0 }
            } else {
                if openStart == nil && predicate(attributes) {
                    openStart = match.range.location
                    openEnd = match.range.location + match.range.length
                    openAttributes = attributes
                    openDepth = depth
                }
                depth += 1
            }
        }
        return blocks
    }

    private static func hasClass(_ attributes: String, _ name: String) -> Bool {
        guard let raw = attributeValue("class", in: attributes) else { return false }
        return raw.split(separator: " ").contains(Substring(name))
    }

    private static func attributeValue(_ name: String, in attributes: String) -> String? {
        let pattern = #"\b"# + name + #"\s*=\s*["']([^"']*)["']"#
        guard let match = regex(pattern, in: attributes).first else { return nil }
        return decoded(at: 1, in: match, text: attributes)
    }

    // MARK: - Text helpers

    private static func normalizeText(_ text: String) -> String {
        var result = text
        while let range = result.range(of: "\n\n\n") {
            result.replaceSubrange(range, with: "\n\n")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripTags(_ html: String) -> String {
        var result = html
        if let brRegex = try? NSRegularExpression(pattern: #"<br\s*/?>"#, options: .caseInsensitive) {
            let matches = brRegex.matches(in: result, range: NSRange(location: 0, length: (result as NSString).length))
            for match in matches.reversed() {
                if let matchRange = Range(match.range, in: result) {
                    result.replaceSubrange(matchRange, with: "\n")
                }
            }
        }
        result = result.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        return decodeEntities(result)
    }

    private static func decodeEntities(_ string: String) -> String {
        let entities: [String: String] = [
            "&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">",
            "&quot;": "\"", "&apos;": "'", "&#39;": "'",
            "&mdash;": "—", "&hellip;": "…", "&middot;": "·",
        ]
        var result = string
        for (key, value) in entities {
            result = result.replacingOccurrences(of: key, with: value)
        }
        result = replaceNumericEntities(in: result)
        return result
    }

    private static func replaceNumericEntities(in string: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "&#(x[0-9a-fA-F]+|[0-9]+);") else {
            return string
        }
        var result = string
        let matches = regex.matches(in: string, range: NSRange(location: 0, length: (string as NSString).length))
        for match in matches.reversed() {
            guard let scalarRange = Range(match.range(at: 1), in: string) else { continue }
            let token = String(string[scalarRange])
            let value: UInt32?
            if token.lowercased().hasPrefix("x") {
                value = UInt32(token.dropFirst(), radix: 16)
            } else {
                value = UInt32(token)
            }
            guard let code = value, let scalar = UnicodeScalar(code) else { continue }
            result.replaceSubrange(Range(match.range, in: result)!, with: String(Character(scalar)))
        }
        return result
    }

    // MARK: - Regex helpers

    private static func regex(_ pattern: String,
                              in text: String,
                              options: NSRegularExpression.Options = []) -> [NSTextCheckingResult] {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: options) else {
            return []
        }
        return expression.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }

    private static func range(from match: NSTextCheckingResult, in text: String) -> Range<String.Index> {
        guard let range = Range(match.range, in: text) else {
            return text.startIndex..<text.startIndex
        }
        return range
    }

    private static func decoded(at index: Int, in match: NSTextCheckingResult, text: String) -> String {
        guard let range = Range(match.range(at: index), in: text) else { return "" }
        return decodeEntities(String(text[range]))
    }

    private static func int(at index: Int, in match: NSTextCheckingResult, text: String) -> Int? {
        guard let range = Range(match.range(at: index), in: text) else { return nil }
        return Int(text[range].trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func isoString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        formatter.timeZone = TimeZone.current
        return formatter.string(from: date)
    }
}
