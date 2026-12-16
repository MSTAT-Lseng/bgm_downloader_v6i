import Foundation

/// A three-component semantic version (`major.minor.patch`).
public struct SourceSemanticVersion: Comparable, Equatable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// Parses a semantic version string such as `"1.0.0"`, `"1.2"`, or `"v1.2.3"`.
    public init?(parsing raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        // Strip optional build/prerelease suffix if present so base numeric tuple can be parsed cleanly.
        if let dashIndex = trimmed.firstIndex(where: { $0 == "-" || $0 == "+" }) {
            trimmed = String(trimmed[..<dashIndex])
        }
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }

        guard let major = Int(parts[0]), major >= 0 else { return nil }
        let minor: Int
        if parts.count >= 2 {
            guard let parsedMinor = Int(parts[1]), parsedMinor >= 0 else { return nil }
            minor = parsedMinor
        } else {
            minor = 0
        }
        let patch: Int
        if parts.count == 3 {
            guard let parsedPatch = Int(parts[2]), parsedPatch >= 0 else { return nil }
            patch = parsedPatch
        } else {
            patch = 0
        }

        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public var description: String {
        "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: SourceSemanticVersion, rhs: SourceSemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

/// Evaluates SemVer compatibility expressions declared in `compatibleParserVersion`.
///
/// Supported syntax:
/// - Wildcards: `"*"`, `"1.x"`, `"1.2.*"`
/// - Exact version: `"1.0.0"` or `"=1.0.0"`
/// - Comparators: `">=1.0.0"`, `"<2.0.0"`, `">1.0.0"`, `"<=1.5.0"`
/// - Space-separated AND sets: `">=1.0.0 <2.0.0"`
/// - Caret ranges: `"^1.2.3"` (`>=1.2.3 <2.0.0`), `"^0.2.3"` (`>=0.2.3 <0.3.0`)
/// - Tilde ranges: `"~1.2.3"` (`>=1.2.3 <1.3.0`)
/// - Hyphen ranges: `"1.0.0 - 1.4.2"` (`>=1.0.0 <=1.4.2`)
/// - Disjunctions (`||`): `"^1.0.0 || ^2.0.0"`
public struct SourceVersionRange: Equatable, Sendable, CustomStringConvertible {
    private enum Operator: Equatable, Sendable {
        case equal
        case greaterThan
        case greaterThanOrEqual
        case lessThan
        case lessThanOrEqual
    }

    private struct Comparator: Equatable, Sendable {
        let op: Operator
        let version: SourceSemanticVersion

        func matches(_ candidate: SourceSemanticVersion) -> Bool {
            switch op {
            case .equal:
                return candidate == version
            case .greaterThan:
                return candidate > version
            case .greaterThanOrEqual:
                return candidate >= version
            case .lessThan:
                return candidate < version
            case .lessThanOrEqual:
                return candidate <= version
            }
        }
    }

    public let rawExpression: String
    private let disjunctions: [[Comparator]]

    public var description: String { rawExpression }

    public init?(parsing expression: String) {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let orClauses = trimmed.components(separatedBy: "||")
        var parsedDisjunctions: [[Comparator]] = []
        parsedDisjunctions.reserveCapacity(orClauses.count)

        for rawClause in orClauses {
            let clause = rawClause.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clause.isEmpty else { return nil }
            guard let comparators = Self.parseConjunction(clause) else { return nil }
            parsedDisjunctions.append(comparators)
        }

        self.rawExpression = trimmed
        self.disjunctions = parsedDisjunctions
    }

    public func contains(_ version: SourceSemanticVersion) -> Bool {
        for conjunction in disjunctions {
            if conjunction.allSatisfy({ $0.matches(version) }) {
                return true
            }
        }
        return false
    }

    // MARK: - Range parsing helpers

    private static func parseConjunction(_ clause: String) -> [Comparator]? {
        // Normalize operator spacing (e.g. ">= 1.0.0" -> ">=1.0.0") before tokenizing.
        var normalized = clause
        for prefix in [">=", "<=", ">", "<", "=", "^", "~"] {
            while let range = normalized.range(of: "\(prefix) ") {
                normalized.replaceSubrange(range, with: prefix)
            }
        }

        let tokens = normalized
            .split(whereSeparator: { $0.isWhitespace || $0 == "," })
            .map(String.init)
        guard !tokens.isEmpty else { return nil }

        var result: [Comparator] = []
        var index = 0
        while index < tokens.count {
            // Check hyphen range: `<low> - <high>`
            if index + 2 < tokens.count, tokens[index + 1] == "-" {
                guard let low = SourceSemanticVersion(parsing: tokens[index]),
                      let highComparators = parseHyphenUpperBound(tokens[index + 2]) else {
                    return nil
                }
                result.append(Comparator(op: .greaterThanOrEqual, version: low))
                result.append(contentsOf: highComparators)
                index += 3
                continue
            }

            guard let comparators = parseSingleToken(tokens[index]) else {
                return nil
            }
            result.append(contentsOf: comparators)
            index += 1
        }
        return result
    }

    private static func parseHyphenUpperBound(_ raw: String) -> [Comparator]? {
        let parts = raw.split(separator: ".")
        if parts.count == 1, let major = Int(parts[0]), major >= 0 {
            return [Comparator(op: .lessThan, version: SourceSemanticVersion(major: major + 1, minor: 0, patch: 0))]
        }
        if parts.count == 2, let major = Int(parts[0]), let minor = Int(parts[1]), major >= 0, minor >= 0 {
            return [Comparator(op: .lessThan, version: SourceSemanticVersion(major: major, minor: minor + 1, patch: 0))]
        }
        guard let exact = SourceSemanticVersion(parsing: raw) else { return nil }
        return [Comparator(op: .lessThanOrEqual, version: exact)]
    }

    private static func parseSingleToken(_ token: String) -> [Comparator]? {
        if token == "*" || token.lowercased() == "x" {
            return [Comparator(op: .greaterThanOrEqual, version: SourceSemanticVersion(major: 0, minor: 0, patch: 0))]
        }

        if token.hasPrefix("^") {
            let body = String(token.dropFirst())
            guard let base = SourceSemanticVersion(parsing: body) else { return nil }
            let upper: SourceSemanticVersion
            if base.major > 0 {
                upper = SourceSemanticVersion(major: base.major + 1, minor: 0, patch: 0)
            } else if base.minor > 0 {
                upper = SourceSemanticVersion(major: 0, minor: base.minor + 1, patch: 0)
            } else {
                upper = SourceSemanticVersion(major: 0, minor: 0, patch: base.patch + 1)
            }
            return [
                Comparator(op: .greaterThanOrEqual, version: base),
                Comparator(op: .lessThan, version: upper),
            ]
        }

        if token.hasPrefix("~") {
            let body = String(token.dropFirst())
            let parts = body.split(separator: ".")
            guard let base = SourceSemanticVersion(parsing: body) else { return nil }
            let upper: SourceSemanticVersion
            if parts.count == 1 {
                upper = SourceSemanticVersion(major: base.major + 1, minor: 0, patch: 0)
            } else {
                upper = SourceSemanticVersion(major: base.major, minor: base.minor + 1, patch: 0)
            }
            return [
                Comparator(op: .greaterThanOrEqual, version: base),
                Comparator(op: .lessThan, version: upper),
            ]
        }

        if token.hasPrefix(">=") {
            guard let version = SourceSemanticVersion(parsing: String(token.dropFirst(2))) else { return nil }
            return [Comparator(op: .greaterThanOrEqual, version: version)]
        }
        if token.hasPrefix("<=") {
            guard let version = SourceSemanticVersion(parsing: String(token.dropFirst(2))) else { return nil }
            return [Comparator(op: .lessThanOrEqual, version: version)]
        }
        if token.hasPrefix(">") {
            guard let version = SourceSemanticVersion(parsing: String(token.dropFirst(1))) else { return nil }
            return [Comparator(op: .greaterThan, version: version)]
        }
        if token.hasPrefix("<") {
            guard let version = SourceSemanticVersion(parsing: String(token.dropFirst(1))) else { return nil }
            return [Comparator(op: .lessThan, version: version)]
        }
        if token.hasPrefix("=") {
            guard let version = SourceSemanticVersion(parsing: String(token.dropFirst(1))) else { return nil }
            return [Comparator(op: .equal, version: version)]
        }

        // Check wildcard minor/patch forms: `1.x`, `1.*`, `1.2.x`, `1.2.*`
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map { $0.lowercased() }
        if (2...3).contains(parts.count), parts.contains(where: { $0 == "x" || $0 == "*" }) {
            guard let major = Int(parts[0]), major >= 0 else { return nil }
            if parts[1] == "x" || parts[1] == "*" {
                return [
                    Comparator(op: .greaterThanOrEqual, version: SourceSemanticVersion(major: major, minor: 0, patch: 0)),
                    Comparator(op: .lessThan, version: SourceSemanticVersion(major: major + 1, minor: 0, patch: 0)),
                ]
            }
            guard let minor = Int(parts[1]), minor >= 0 else { return nil }
            if parts.count == 3 && (parts[2] == "x" || parts[2] == "*") {
                return [
                    Comparator(op: .greaterThanOrEqual, version: SourceSemanticVersion(major: major, minor: minor, patch: 0)),
                    Comparator(op: .lessThan, version: SourceSemanticVersion(major: major, minor: minor + 1, patch: 0)),
                ]
            }
            return nil
        }

        guard let exact = SourceSemanticVersion(parsing: token) else { return nil }
        return [Comparator(op: .equal, version: exact)]
    }
}
