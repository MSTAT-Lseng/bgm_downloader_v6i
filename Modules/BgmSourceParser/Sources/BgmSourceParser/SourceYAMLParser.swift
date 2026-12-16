import Foundation

/// Pure-Swift YAML 1.2 subset parser tailored for `manifest.yaml` / `manifest.yml` files.
///
/// Supports:
/// - Block mappings (`key: value`, nested mappings, quoted & unquoted keys)
/// - Block sequences (`- item`, nested sequences, compact `- key: value` mappings, indentless sequences under keys)
/// - Literal (`|`, `|-`, `|+`) and folded (`>`, `>-`, `>+`) multi-line block scalars
/// - Flow sequences (`[...]`) and flow mappings (`{...}`)
/// - Single-quoted (`'...'`) and double-quoted (`"..."`) strings with standard escape sequences
/// - YAML 1.2 core schema scalars (`null`/`~`, `true`/`false`, integers, floats, strings)
/// - Full-line and inline `#` comments, plus `---` / `...` document markers
public enum SourceYAMLParser {

    private struct Line {
        let number: Int
        let raw: String
        let indent: Int
        let trimmed: String
        let isBlankOrComment: Bool
    }

    /// Parses a YAML document string into a `SourceValue`.
    public static func parse(_ text: String) throws -> SourceValue {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        var lines: [Line] = []
        lines.reserveCapacity(rawLines.count)

        for (idx, rawLine) in rawLines.enumerated() {
            let lineNumber = idx + 1
            var spaceCount = 0
            for ch in rawLine {
                if ch == " " {
                    spaceCount += 1
                } else if ch == "\t" {
                    throw SourceParserError.invalidYAML(
                        line: lineNumber,
                        message: "YAML indentation must use spaces instead of tabs."
                    )
                } else {
                    break
                }
            }
            let stripped = stripComment(from: String(rawLine.dropFirst(spaceCount)))
                .trimmingCharacters(in: .whitespaces)
            let isBlank = stripped.isEmpty
            lines.append(
                Line(
                    number: lineNumber,
                    raw: rawLine,
                    indent: spaceCount,
                    trimmed: stripped,
                    isBlankOrComment: isBlank
                )
            )
        }

        var index = 0
        skipIgnorableLines(lines, index: &index)

        // Handle optional document start marker `---`
        if index < lines.count {
            let first = lines[index].trimmed
            if first == "---" {
                index += 1
                skipIgnorableLines(lines, index: &index)
            } else if first.hasPrefix("--- ") {
                let inlineAfterMarker = String(first.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                return try parseInlineValue(inlineAfterMarker, lineNumber: lines[index].number)
            }
        }

        if index >= lines.count || lines[index].trimmed == "..." {
            return .null
        }

        let rootIndent = lines[index].indent
        let value = try parseBlockNode(lines: lines, index: &index, expectedIndent: rootIndent, allowIndentlessSequence: true)

        skipIgnorableLines(lines, index: &index)
        if index < lines.count, lines[index].trimmed == "..." {
            index += 1
            skipIgnorableLines(lines, index: &index)
        }
        if index < lines.count {
            throw SourceParserError.invalidYAML(
                line: lines[index].number,
                message: "Unexpected trailing content: '\(lines[index].trimmed)'."
            )
        }
        return value
    }

    // MARK: - Block parsing

    private static func skipIgnorableLines(_ lines: [Line], index: inout Int) {
        while index < lines.count && lines[index].isBlankOrComment {
            index += 1
        }
    }

    private static func parseBlockNode(
        lines: [Line],
        index: inout Int,
        expectedIndent: Int,
        allowIndentlessSequence: Bool
    ) throws -> SourceValue {
        skipIgnorableLines(lines, index: &index)
        guard index < lines.count else { return .null }

        let line = lines[index]
        if line.trimmed == "..." {
            return .null
        }

        if isSequenceItem(line.trimmed) {
            return try parseBlockSequence(lines: lines, index: &index, sequenceIndent: line.indent)
        }

        if splitKeyValue(line.trimmed) != nil {
            return try parseBlockMapping(lines: lines, index: &index, mappingIndent: line.indent)
        }

        // Single line flow or scalar node
        index += 1
        return try parseInlineValue(line.trimmed, lineNumber: line.number)
    }

    private static func isSequenceItem(_ trimmed: String) -> Bool {
        trimmed == "-" || trimmed.hasPrefix("- ")
    }

    private static func parseBlockSequence(
        lines: [Line],
        index: inout Int,
        sequenceIndent: Int
    ) throws -> SourceValue {
        var items: [SourceValue] = []

        while index < lines.count {
            skipIgnorableLines(lines, index: &index)
            guard index < lines.count else { break }
            let line = lines[index]
            if line.trimmed == "..." || line.indent < sequenceIndent {
                break
            }
            if line.indent > sequenceIndent {
                throw SourceParserError.invalidYAML(
                    line: line.number,
                    message: "Unexpected indentation inside sequence."
                )
            }
            guard isSequenceItem(line.trimmed) else {
                break
            }

            let remainder: String
            if line.trimmed == "-" {
                remainder = ""
            } else {
                remainder = String(line.trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }

            index += 1

            if remainder.isEmpty {
                skipIgnorableLines(lines, index: &index)
                if index >= lines.count || lines[index].indent <= sequenceIndent || lines[index].trimmed == "..." {
                    items.append(.null)
                } else {
                    let nestedIndent = lines[index].indent
                    let item = try parseBlockNode(
                        lines: lines,
                        index: &index,
                        expectedIndent: nestedIndent,
                        allowIndentlessSequence: false
                    )
                    items.append(item)
                }
                continue
            }

            // Block scalar right after `-`: e.g. `- |`
            if let scalarSpec = parseBlockScalarHeader(remainder) {
                let text = try readBlockScalar(
                    lines: lines,
                    index: &index,
                    parentIndent: sequenceIndent,
                    spec: scalarSpec,
                    headerLine: line.number
                )
                items.append(.string(text))
                continue
            }

            // Compact inline mapping inside sequence item: `- key: value`
            if !remainder.hasPrefix("[") && !remainder.hasPrefix("{"),
               let (firstKeyRaw, firstValueRaw) = splitKeyValue(remainder) {
                let firstKey = try parseKey(firstKeyRaw, lineNumber: line.number)
                let itemMappingIndent = line.indent + 2
                var dict: [String: SourceValue] = [:]

                dict[firstKey] = try resolveMappingEntryValue(
                    rawValue: firstValueRaw,
                    lineNumber: line.number,
                    parentIndent: itemMappingIndent,
                    lines: lines,
                    index: &index
                )

                // Read any continuation keys aligned at >= itemMappingIndent
                skipIgnorableLines(lines, index: &index)
                if index < lines.count,
                   lines[index].indent >= itemMappingIndent,
                   lines[index].trimmed != "...",
                   !isSequenceItem(lines[index].trimmed),
                   splitKeyValue(lines[index].trimmed) != nil {
                    let continuationIndent = lines[index].indent
                    let rest = try parseBlockMappingEntries(
                        lines: lines,
                        index: &index,
                        mappingIndent: continuationIndent
                    )
                    for (k, v) in rest {
                        dict[k] = v
                    }
                }

                items.append(.object(dict))
                continue
            }

            // Nested inline sequence `- - foo`
            if isSequenceItem(remainder) {
                // Re-interpret nested item cleanly when written on one line
                let innerText = remainder == "-" ? "" : String(remainder.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                let innerVal = innerText.isEmpty ? SourceValue.null : try parseInlineValue(innerText, lineNumber: line.number)
                items.append(.array([innerVal]))
                continue
            }

            let value = try parseInlineValue(remainder, lineNumber: line.number)
            items.append(value)
        }

        return .array(items)
    }

    private static func parseBlockMapping(
        lines: [Line],
        index: inout Int,
        mappingIndent: Int
    ) throws -> SourceValue {
        let dict = try parseBlockMappingEntries(lines: lines, index: &index, mappingIndent: mappingIndent)
        return .object(dict)
    }

    private static func parseBlockMappingEntries(
        lines: [Line],
        index: inout Int,
        mappingIndent: Int
    ) throws -> [String: SourceValue] {
        var result: [String: SourceValue] = [:]

        while index < lines.count {
            skipIgnorableLines(lines, index: &index)
            guard index < lines.count else { break }
            let line = lines[index]
            if line.trimmed == "..." || line.indent < mappingIndent {
                break
            }
            if line.indent > mappingIndent {
                throw SourceParserError.invalidYAML(
                    line: line.number,
                    message: "Unexpected indentation inside mapping."
                )
            }
            if isSequenceItem(line.trimmed) {
                break
            }

            guard let (rawKey, rawValue) = splitKeyValue(line.trimmed) else {
                throw SourceParserError.invalidYAML(
                    line: line.number,
                    message: "Expected 'key: value' mapping entry, found '\(line.trimmed)'."
                )
            }

            let key = try parseKey(rawKey, lineNumber: line.number)
            index += 1

            result[key] = try resolveMappingEntryValue(
                rawValue: rawValue,
                lineNumber: line.number,
                parentIndent: mappingIndent,
                lines: lines,
                index: &index
            )
        }

        return result
    }

    private static func resolveMappingEntryValue(
        rawValue: String,
        lineNumber: Int,
        parentIndent: Int,
        lines: [Line],
        index: inout Int
    ) throws -> SourceValue {
        let trimmedValue = rawValue.trimmingCharacters(in: .whitespaces)

        if let scalarSpec = parseBlockScalarHeader(trimmedValue) {
            let content = try readBlockScalar(
                lines: lines,
                index: &index,
                parentIndent: parentIndent,
                spec: scalarSpec,
                headerLine: lineNumber
            )
            return .string(content)
        }

        if trimmedValue.isEmpty {
            skipIgnorableLines(lines, index: &index)
            guard index < lines.count else {
                return .null
            }
            let next = lines[index]
            if next.trimmed == "..." {
                return .null
            }
            // YAML allows indentless sequence directly beneath a mapping key (`indent == parentIndent` and starts with `-`).
            if next.indent > parentIndent || (next.indent == parentIndent && isSequenceItem(next.trimmed)) {
                return try parseBlockNode(
                    lines: lines,
                    index: &index,
                    expectedIndent: next.indent,
                    allowIndentlessSequence: true
                )
            }
            return .null
        }

        // Handle multi-line flow collections if `[` or `{` is unclosed on the current line.
        if (trimmedValue.hasPrefix("[") || trimmedValue.hasPrefix("{")) && !isBalancedFlow(trimmedValue) {
            var accumulated = trimmedValue
            while index < lines.count && !isBalancedFlow(accumulated) {
                let nextLine = lines[index]
                index += 1
                if !nextLine.isBlankOrComment {
                    accumulated += " " + nextLine.trimmed
                }
            }
            return try parseInlineValue(accumulated, lineNumber: lineNumber)
        }

        return try parseInlineValue(trimmedValue, lineNumber: lineNumber)
    }

    // MARK: - Block scalars (`|` and `>`)

    private enum Chomping {
        case clip
        case strip
        case keep
    }

    private struct BlockScalarSpec {
        let folded: Bool
        let chomping: Chomping
        let explicitIndentOffset: Int?
    }

    private static func parseBlockScalarHeader(_ text: String) -> BlockScalarSpec? {
        guard let first = text.first, first == "|" || first == ">" else {
            return nil
        }
        let folded = (first == ">")
        var chomping: Chomping = .clip
        var explicitIndent: Int?

        let rest = text.dropFirst()
        for ch in rest {
            if ch == "-" && chomping == .clip {
                chomping = .strip
            } else if ch == "+" && chomping == .clip {
                chomping = .keep
            } else if let digit = ch.wholeNumberValue, (1...9).contains(digit), explicitIndent == nil {
                explicitIndent = digit
            } else {
                return nil
            }
        }
        return BlockScalarSpec(folded: folded, chomping: chomping, explicitIndentOffset: explicitIndent)
    }

    private static func readBlockScalar(
        lines: [Line],
        index: inout Int,
        parentIndent: Int,
        spec: BlockScalarSpec,
        headerLine: Int
    ) throws -> String {
        var captured: [(raw: String, indent: Int, isEmpty: Bool, number: Int)] = []
        var contentIndent: Int? = spec.explicitIndentOffset.map { parentIndent + $0 }

        while index < lines.count {
            let line = lines[index]
            let isOnlySpaces = line.raw.allSatisfy { $0 == " " }
            if isOnlySpaces {
                captured.append((raw: line.raw, indent: line.raw.count, isEmpty: true, number: line.number))
                index += 1
                continue
            }

            if let requiredIndent = contentIndent {
                if line.indent < requiredIndent {
                    break
                }
            } else {
                if line.indent <= parentIndent {
                    break
                }
                contentIndent = line.indent
            }

            captured.append((raw: line.raw, indent: line.indent, isEmpty: false, number: line.number))
            index += 1
        }

        guard let effectiveIndent = contentIndent else {
            return ""
        }

        var contentLines: [String] = []
        contentLines.reserveCapacity(captured.count)
        for entry in captured {
            if entry.raw.count >= effectiveIndent {
                contentLines.append(String(entry.raw.dropFirst(effectiveIndent)))
            } else {
                // Pure blank lines shorter than effectiveIndent become empty lines.
                contentLines.append("")
            }
        }

        // Count trailing empty lines for chomping
        var trailingBlankCount = 0
        while let last = contentLines.last, last.isEmpty {
            contentLines.removeLast()
            trailingBlankCount += 1
        }

        if contentLines.isEmpty {
            switch spec.chomping {
            case .keep where trailingBlankCount > 0:
                return String(repeating: "\n", count: trailingBlankCount)
            default:
                return ""
            }
        }

        let body: String
        if !spec.folded {
            body = contentLines.joined(separator: "\n")
        } else {
            body = foldBlockLines(contentLines)
        }

        switch spec.chomping {
        case .strip:
            return body
        case .clip:
            return body + "\n"
        case .keep:
            return body + "\n" + String(repeating: "\n", count: trailingBlankCount)
        }
    }

    private static func foldBlockLines(_ lines: [String]) -> String {
        var result = ""
        for i in 0..<lines.count {
            let current = lines[i]
            let currentIsIndented = current.hasPrefix(" ")
            result += current

            guard i + 1 < lines.count else { break }
            let next = lines[i + 1]
            let nextIsIndented = next.hasPrefix(" ")

            if current.isEmpty || next.isEmpty || currentIsIndented || nextIsIndented {
                // In YAML folded scalars, empty lines separate paragraphs:
                // adjacent non-empty -> empty consumes the line break before empty so one blank line becomes `\n\n`.
                if !current.isEmpty && next.isEmpty {
                    continue
                }
                result += "\n"
            } else {
                result += " "
            }
        }
        return result
    }

    // MARK: - Key / Value splitting & comment stripping

    /// Strips a trailing `# ...` comment when `#` is outside quotes and either at index 0 or preceded by whitespace.
    private static func stripComment(from line: String) -> String {
        var inSingleQuote = false
        var inDoubleQuote = false
        var escaped = false
        var previousWasWhitespace = true

        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inDoubleQuote {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inDoubleQuote = false
                }
                previousWasWhitespace = false
                i += 1
                continue
            }

            if inSingleQuote {
                if ch == "'" {
                    if i + 1 < chars.count && chars[i + 1] == "'" {
                        i += 2
                        continue
                    }
                    inSingleQuote = false
                }
                previousWasWhitespace = false
                i += 1
                continue
            }

            if ch == "\"" {
                inDoubleQuote = true
                previousWasWhitespace = false
            } else if ch == "'" {
                inSingleQuote = true
                previousWasWhitespace = false
            } else if ch == "#" && previousWasWhitespace {
                return String(chars[0..<i])
            } else {
                previousWasWhitespace = ch.isWhitespace
            }
            i += 1
        }
        return line
    }

    /// Splits a YAML mapping entry `key: value` outside quotes and flow brackets.
    /// A colon separates key and value only when at end-of-string or followed by whitespace.
    private static func splitKeyValue(_ text: String) -> (key: String, value: String)? {
        if text.hasPrefix("[") || text.hasPrefix("{") {
            return nil
        }

        let chars = Array(text)
        var inSingleQuote = false
        var inDoubleQuote = false
        var escaped = false
        var flowDepth = 0

        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inDoubleQuote {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inDoubleQuote = false
                }
                i += 1
                continue
            }

            if inSingleQuote {
                if ch == "'" {
                    if i + 1 < chars.count && chars[i + 1] == "'" {
                        i += 2
                        continue
                    }
                    inSingleQuote = false
                }
                i += 1
                continue
            }

            switch ch {
            case "\"":
                inDoubleQuote = true
            case "'":
                inSingleQuote = true
            case "[", "{":
                flowDepth += 1
            case "]", "}":
                flowDepth = max(0, flowDepth - 1)
            case ":" where flowDepth == 0:
                let isEnd = (i + 1 == chars.count)
                let followedBySpace = (!isEnd && chars[i + 1].isWhitespace)
                if isEnd || followedBySpace {
                    let key = String(chars[0..<i]).trimmingCharacters(in: .whitespaces)
                    guard !key.isEmpty else { return nil }
                    let value = isEnd ? "" : String(chars[(i + 1)...]).trimmingCharacters(in: .whitespaces)
                    return (key, value)
                }
            default:
                break
            }
            i += 1
        }
        return nil
    }

    private static func parseKey(_ rawKey: String, lineNumber: Int) throws -> String {
        let trimmed = rawKey.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("\"") {
            return try unquoteDouble(trimmed, lineNumber: lineNumber)
        }
        if trimmed.hasPrefix("'") {
            return try unquoteSingle(trimmed, lineNumber: lineNumber)
        }
        return trimmed
    }

    // MARK: - Inline & Flow parsing

    private static func isBalancedFlow(_ text: String) -> Bool {
        var inSingle = false
        var inDouble = false
        var escaped = false
        var bracketDepth = 0
        var braceDepth = 0
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inDouble {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inDouble = false
                }
                i += 1
                continue
            }
            if inSingle {
                if ch == "'" {
                    if i + 1 < chars.count && chars[i + 1] == "'" {
                        i += 2
                        continue
                    }
                    inSingle = false
                }
                i += 1
                continue
            }
            switch ch {
            case "\"": inDouble = true
            case "'": inSingle = true
            case "[": bracketDepth += 1
            case "]": bracketDepth -= 1
            case "{": braceDepth += 1
            case "}": braceDepth -= 1
            default: break
            }
            i += 1
        }
        return !inSingle && !inDouble && bracketDepth == 0 && braceDepth == 0
    }

    private static func parseInlineValue(_ raw: String, lineNumber: Int) throws -> SourceValue {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            return .null
        }
        if trimmed.hasPrefix("\"") {
            return .string(try unquoteDouble(trimmed, lineNumber: lineNumber))
        }
        if trimmed.hasPrefix("'") {
            return .string(try unquoteSingle(trimmed, lineNumber: lineNumber))
        }
        if trimmed.hasPrefix("[") {
            return try parseFlowSequence(trimmed, lineNumber: lineNumber)
        }
        if trimmed.hasPrefix("{") {
            return try parseFlowMapping(trimmed, lineNumber: lineNumber)
        }
        return parsePlainScalar(trimmed)
    }

    private static func parseFlowSequence(_ raw: String, lineNumber: Int) throws -> SourceValue {
        guard raw.hasPrefix("["), raw.hasSuffix("]") else {
            throw SourceParserError.invalidYAML(line: lineNumber, message: "Unclosed flow sequence: \(raw)")
        }
        let inner = String(raw.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        if inner.isEmpty {
            return .array([])
        }
        let parts = try splitFlowItems(inner, lineNumber: lineNumber)
        var items: [SourceValue] = []
        items.reserveCapacity(parts.count)
        for part in parts {
            let itemText = part.trimmingCharacters(in: .whitespaces)
            if itemText.isEmpty { continue }
            items.append(try parseInlineValue(itemText, lineNumber: lineNumber))
        }
        return .array(items)
    }

    private static func parseFlowMapping(_ raw: String, lineNumber: Int) throws -> SourceValue {
        guard raw.hasPrefix("{"), raw.hasSuffix("}") else {
            throw SourceParserError.invalidYAML(line: lineNumber, message: "Unclosed flow mapping: \(raw)")
        }
        let inner = String(raw.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        if inner.isEmpty {
            return .object([:])
        }
        let parts = try splitFlowItems(inner, lineNumber: lineNumber)
        var dict: [String: SourceValue] = [:]
        for part in parts {
            let entryText = part.trimmingCharacters(in: .whitespaces)
            if entryText.isEmpty { continue }
            guard let (rawKey, rawVal) = splitFlowKeyValue(entryText) else {
                throw SourceParserError.invalidYAML(
                    line: lineNumber,
                    message: "Invalid flow mapping entry: '\(entryText)'."
                )
            }
            let key = try parseKey(rawKey, lineNumber: lineNumber)
            let value = try parseInlineValue(rawVal, lineNumber: lineNumber)
            dict[key] = value
        }
        return .object(dict)
    }

    private static func splitFlowItems(_ text: String, lineNumber: Int) throws -> [String] {
        var result: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var escaped = false
        var depth = 0
        let chars = Array(text)
        var i = 0

        while i < chars.count {
            let ch = chars[i]
            if inDouble {
                current.append(ch)
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inDouble = false
                }
                i += 1
                continue
            }
            if inSingle {
                current.append(ch)
                if ch == "'" {
                    if i + 1 < chars.count && chars[i + 1] == "'" {
                        current.append(chars[i + 1])
                        i += 2
                        continue
                    }
                    inSingle = false
                }
                i += 1
                continue
            }

            switch ch {
            case "\"":
                inDouble = true
                current.append(ch)
            case "'":
                inSingle = true
                current.append(ch)
            case "[", "{":
                depth += 1
                current.append(ch)
            case "]", "}":
                depth -= 1
                if depth < 0 {
                    throw SourceParserError.invalidYAML(line: lineNumber, message: "Mismatched closing bracket in flow collection.")
                }
                current.append(ch)
            case "," where depth == 0:
                result.append(current)
                current = ""
            default:
                current.append(ch)
            }
            i += 1
        }

        if inSingle || inDouble || depth != 0 {
            throw SourceParserError.invalidYAML(line: lineNumber, message: "Unterminated quote or nested bracket in flow collection.")
        }
        result.append(current)
        return result
    }

    /// Flow mapping allows `{ "a": 1 }` (no space after colon when key is quoted) as well as `{ a: 1 }`.
    private static func splitFlowKeyValue(_ text: String) -> (key: String, value: String)? {
        let chars = Array(text)
        var inSingle = false
        var inDouble = false
        var escaped = false
        var depth = 0
        var keyWasQuoted = false
        var i = 0

        while i < chars.count {
            let ch = chars[i]
            if inDouble {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inDouble = false
                    keyWasQuoted = true
                }
                i += 1
                continue
            }
            if inSingle {
                if ch == "'" {
                    if i + 1 < chars.count && chars[i + 1] == "'" {
                        i += 2
                        continue
                    }
                    inSingle = false
                    keyWasQuoted = true
                }
                i += 1
                continue
            }

            switch ch {
            case "\"":
                inDouble = true
            case "'":
                inSingle = true
            case "[", "{":
                depth += 1
            case "]", "}":
                depth = max(0, depth - 1)
            case ":" where depth == 0:
                let isEnd = (i + 1 == chars.count)
                let followedBySpace = (!isEnd && chars[i + 1].isWhitespace)
                if isEnd || followedBySpace || keyWasQuoted {
                    let key = String(chars[0..<i]).trimmingCharacters(in: .whitespaces)
                    guard !key.isEmpty else { return nil }
                    let value = isEnd ? "" : String(chars[(i + 1)...]).trimmingCharacters(in: .whitespaces)
                    return (key, value)
                }
            default:
                break
            }
            i += 1
        }
        return nil
    }

    // MARK: - String unquoting & scalar typing

    private static func unquoteSingle(_ text: String, lineNumber: Int) throws -> String {
        guard text.count >= 2, text.hasPrefix("'"), text.hasSuffix("'") else {
            throw SourceParserError.invalidYAML(line: lineNumber, message: "Unterminated single-quoted string.")
        }
        let body = String(text.dropFirst().dropLast())
        return body.replacingOccurrences(of: "''", with: "'")
    }

    private static func unquoteDouble(_ text: String, lineNumber: Int) throws -> String {
        guard text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") else {
            throw SourceParserError.invalidYAML(line: lineNumber, message: "Unterminated double-quoted string.")
        }
        let chars = Array(text.dropFirst().dropLast())
        var out = ""
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch != "\\" {
                out.append(ch)
                i += 1
                continue
            }
            i += 1
            guard i < chars.count else {
                throw SourceParserError.invalidYAML(line: lineNumber, message: "Trailing backslash in double-quoted string.")
            }
            let esc = chars[i]
            switch esc {
            case "\"": out.append("\"")
            case "\\": out.append("\\")
            case "/": out.append("/")
            case "n": out.append("\n")
            case "r": out.append("\r")
            case "t": out.append("\t")
            case "b": out.append("\u{08}")
            case "f": out.append("\u{0C}")
            case "0": out.append("\0")
            case "u":
                guard i + 4 < chars.count else {
                    throw SourceParserError.invalidYAML(line: lineNumber, message: "Incomplete \\uXXXX escape.")
                }
                let hex = String(chars[(i + 1)...(i + 4)])
                guard let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) else {
                    throw SourceParserError.invalidYAML(line: lineNumber, message: "Invalid \\u\(hex) escape.")
                }
                out.append(Character(scalar))
                i += 4
            case "U":
                guard i + 8 < chars.count else {
                    throw SourceParserError.invalidYAML(line: lineNumber, message: "Incomplete \\UXXXXXXXX escape.")
                }
                let hex = String(chars[(i + 1)...(i + 8)])
                guard let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) else {
                    throw SourceParserError.invalidYAML(line: lineNumber, message: "Invalid \\U\(hex) escape.")
                }
                out.append(Character(scalar))
                i += 8
            default:
                out.append(esc)
            }
            i += 1
        }
        return out
    }

    private static func parsePlainScalar(_ token: String) -> SourceValue {
        switch token {
        case "~", "null", "Null", "NULL":
            return .null
        case "true", "True", "TRUE":
            return .bool(true)
        case "false", "False", "FALSE":
            return .bool(false)
        default:
            break
        }

        // Integer check (no leading zero except single "0" or "0x..." hex)
        if token.hasPrefix("0x") || token.hasPrefix("0X") {
            if let hexVal = Int(token.dropFirst(2), radix: 16) {
                return .int(hexVal)
            }
        } else if let intVal = parsePlainInteger(token) {
            return .int(intVal)
        }

        if let doubleVal = parsePlainDouble(token) {
            return .double(doubleVal)
        }

        return .string(token)
    }

    private static func parsePlainInteger(_ text: String) -> Int? {
        var slice = text[...]
        var sign = 1
        if slice.first == "-" {
            sign = -1
            slice = slice.dropFirst()
        } else if slice.first == "+" {
            slice = slice.dropFirst()
        }
        guard !slice.isEmpty, slice.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }
        if slice.count > 1 && slice.first == "0" {
            // Preserve leading-zero strings like "01" as strings rather than ambiguous octal.
            return nil
        }
        guard let unsigned = Int(slice) else { return nil }
        return sign * unsigned
    }

    private static func parsePlainDouble(_ text: String) -> Double? {
        // Must look like a single floating-point number (e.g. "1.5", "-0.25", "1e5"), not a multi-dot SemVer like "1.0.0".
        let dotCount = text.filter { $0 == "." }.count
        let hasExponent = text.contains("e") || text.contains("E")
        guard (dotCount == 1 || (dotCount == 0 && hasExponent)) else {
            return nil
        }
        let allowed = CharacterSet(charactersIn: "0123456789+-eE.")
        guard text.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
        guard let value = Double(text), value.isFinite else {
            return nil
        }
        return value
    }
}
