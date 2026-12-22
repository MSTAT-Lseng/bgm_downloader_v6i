// BgmURLRewrite
// Thread-safe, file-backed store and URLRewriting implementation.

import BgmCore
import Foundation

/// Summary of importing a batch of URL rewrite rules.
public struct URLRewriteImportSummary: Equatable, Sendable {
    public let inserted: Int
    public let updated: Int
    public let skipped: Int
    public let invalid: Int

    public init(inserted: Int, updated: Int, skipped: Int, invalid: Int) {
        self.inserted = inserted
        self.updated = updated
        self.skipped = skipped
        self.invalid = invalid
    }

    public var didChange: Bool {
        inserted > 0 || updated > 0
    }
}

/// Persistent store for URL rewrite rules.
///
/// The array order is the exact match priority order (index 0 is tried first).
/// All access is synchronized with an `NSLock` so `rewrittenURL(for:)` can be called
/// safely from any thread, including synchronous HTTP transport threads.
public final class URLRewriteStore: URLRewriting, @unchecked Sendable {
    /// Default location of the JSON rules file under Application Support.
    public static let defaultFileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("BgmDownloader/url-rewrite-rules.json", isDirectory: false)
    }()

    public static let shared = URLRewriteStore()

    /// Posted on the main queue after every successful rule mutation.
    public static let didChangeNotification = Notification.Name("URLRewriteStoreDidChange")

    private let fileURL: URL
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var rules: [URLRewriteRule]
    private var regexCache: [String: NSRegularExpression] = [:]
    private var invalidPatterns: Set<String> = []

    public init(
        fileURL: URL = URLRewriteStore.defaultFileURL,
        builtInRules: [URLRewriteBuiltInRule] = URLRewriteBuiltInRules.all,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.fileURL = fileURL
        self.now = now
        self.rules = Self.loadRules(from: fileURL, now: now)
        syncBuiltInRules(builtInRules)
    }

    // MARK: - Queries

    public func listRules() -> [URLRewriteRule] {
        lock.lock()
        let snapshot = rules
        lock.unlock()
        return snapshot
    }

    // MARK: - URLRewriting

    public func rewrittenURL(for url: URL) -> URL {
        lock.lock()
        let snapshot = rules
        lock.unlock()

        let result = URLRewriteEngine.rewrite(url, rules: snapshot) { [weak self] pattern in
            self?.compiledRegex(for: pattern)
        }
        if result.url != url, let rule = result.rule {
            BgmURLRewrite.logger.v(
                "Rewrote URL via rule '\(rule.name)': \(url.absoluteString) -> \(result.url.absoluteString)"
            )
        }
        return result.url
    }

    // MARK: - Mutations

    @discardableResult
    public func addRule(
        name: String,
        originalURLPattern: String,
        replacementURL: String,
        version: Int
    ) throws -> URLRewriteRule {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPattern = originalURLPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedReplacement = replacementURL.trimmingCharacters(in: .whitespacesAndNewlines)

        try Self.validateFields(
            name: trimmedName,
            pattern: trimmedPattern,
            version: version
        )

        lock.lock()
        defer { lock.unlock() }

        if rules.contains(where: { $0.name == trimmedName }) {
            throw URLRewriteStoreError.duplicateName(trimmedName)
        }

        let newRule = URLRewriteRule(
            id: UUID(),
            name: trimmedName,
            originalURLPattern: trimmedPattern,
            replacementURL: trimmedReplacement,
            version: version,
            isBuiltIn: false,
            createdAt: now()
        )
        var updated = rules
        updated.insert(newRule, at: 0)
        try persist(updated)
        rules = updated
        notifyDidChange()
        return newRule
    }

    public func updateRule(
        id: UUID,
        name: String,
        originalURLPattern: String,
        replacementURL: String,
        version: Int
    ) throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPattern = originalURLPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedReplacement = replacementURL.trimmingCharacters(in: .whitespacesAndNewlines)

        lock.lock()
        defer { lock.unlock() }

        guard let index = rules.firstIndex(where: { $0.id == id }) else {
            throw URLRewriteStoreError.ruleNotFound
        }

        var updated = rules
        let existing = updated[index]

        if existing.isBuiltIn {
            guard trimmedName == existing.name,
                  trimmedPattern == existing.originalURLPattern,
                  version == existing.version else {
                throw URLRewriteStoreError.builtInRuleFieldLocked
            }
            updated[index].replacementURL = trimmedReplacement
        } else {
            try Self.validateFields(
                name: trimmedName,
                pattern: trimmedPattern,
                version: version
            )
            if rules.enumerated().contains(where: { $0.offset != index && $0.element.name == trimmedName }) {
                throw URLRewriteStoreError.duplicateName(trimmedName)
            }
            updated[index].name = trimmedName
            updated[index].originalURLPattern = trimmedPattern
            updated[index].replacementURL = trimmedReplacement
            updated[index].version = version
        }

        try persist(updated)
        rules = updated
        notifyDidChange()
    }

    public func deleteRule(id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }

        guard let index = rules.firstIndex(where: { $0.id == id }) else {
            throw URLRewriteStoreError.ruleNotFound
        }
        guard !rules[index].isBuiltIn else {
            throw URLRewriteStoreError.builtInRuleNotDeletable
        }

        var updated = rules
        updated.remove(at: index)
        try persist(updated)
        rules = updated
        notifyDidChange()
    }

    public func moveRule(from sourceIndex: Int, to destinationIndex: Int) throws {
        lock.lock()
        defer { lock.unlock() }

        guard rules.indices.contains(sourceIndex),
              rules.indices.contains(destinationIndex) else {
            throw URLRewriteStoreError.ruleNotFound
        }
        guard sourceIndex != destinationIndex else { return }

        var updated = rules
        let moved = updated.remove(at: sourceIndex)
        updated.insert(moved, at: destinationIndex)
        try persist(updated)
        rules = updated
        notifyDidChange()
    }

    /// Merges imported rules into the local store.
    ///
    /// - Imported `isBuiltIn` and `id` values are ignored.
    /// - Invalid entries (empty name/pattern, uncompilable regex, negative version, or
    ///   duplicate name within the same batch after the first) are counted as `invalid`.
    /// - New rules are inserted as one block at index 0 in archive order.
    /// - Existing built-in rules are always skipped.
    /// - Existing user rules are updated in place only when `imported.version > local.version`.
    public func importRules(_ imported: [URLRewriteRule]) throws -> URLRewriteImportSummary {
        lock.lock()
        defer { lock.unlock() }

        var updatedRules = rules
        var seenBatchNames = Set<String>()
        var newEntries: [URLRewriteRule] = []
        var inserted = 0
        var updated = 0
        var skipped = 0
        var invalid = 0

        for candidate in imported {
            let trimmedName = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedPattern = candidate.originalURLPattern.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedReplacement = candidate.replacementURL.trimmingCharacters(in: .whitespacesAndNewlines)

            guard !trimmedName.isEmpty,
                  !trimmedPattern.isEmpty,
                  candidate.version >= 0,
                  (try? NSRegularExpression(pattern: trimmedPattern)) != nil,
                  !seenBatchNames.contains(trimmedName) else {
                invalid += 1
                continue
            }
            seenBatchNames.insert(trimmedName)

            if let existingIndex = updatedRules.firstIndex(where: { $0.name == trimmedName }) {
                let existing = updatedRules[existingIndex]
                if existing.isBuiltIn {
                    skipped += 1
                } else if candidate.version > existing.version {
                    updatedRules[existingIndex].originalURLPattern = trimmedPattern
                    updatedRules[existingIndex].replacementURL = trimmedReplacement
                    updatedRules[existingIndex].version = candidate.version
                    updated += 1
                } else {
                    skipped += 1
                }
            } else {
                let newRule = URLRewriteRule(
                    id: UUID(),
                    name: trimmedName,
                    originalURLPattern: trimmedPattern,
                    replacementURL: trimmedReplacement,
                    version: candidate.version,
                    isBuiltIn: false,
                    createdAt: candidate.createdAt
                )
                newEntries.append(newRule)
                inserted += 1
            }
        }

        if !newEntries.isEmpty {
            updatedRules.insert(contentsOf: newEntries, at: 0)
        }

        let summary = URLRewriteImportSummary(
            inserted: inserted,
            updated: updated,
            skipped: skipped,
            invalid: invalid
        )
        if summary.didChange {
            try persist(updatedRules)
            rules = updatedRules
            notifyDidChange()
        }
        return summary
    }

    // MARK: - Built-in synchronization

    private func syncBuiltInRules(_ builtInRules: [URLRewriteBuiltInRule]) {
        lock.lock()
        defer { lock.unlock() }

        let builtInNames = Set(builtInRules.map(\.name))
        var updated = rules
        var didChange = false

        // (a) Remove stored built-in rules no longer present in the bundled list.
        let countBeforeRemoval = updated.count
        updated.removeAll { $0.isBuiltIn && !builtInNames.contains($0.name) }
        if updated.count != countBeforeRemoval {
            didChange = true
        }

        // (b) Update existing rules or collect newly added built-in rules.
        var toInsert: [URLRewriteRule] = []
        let timestamp = now()
        for builtIn in builtInRules {
            if let existingIndex = updated.firstIndex(where: { $0.name == builtIn.name }) {
                let existing = updated[existingIndex]
                if existing.isBuiltIn {
                    if builtIn.version > existing.version {
                        updated[existingIndex].originalURLPattern = builtIn.originalURLPattern
                        updated[existingIndex].replacementURL = builtIn.replacementURL
                        updated[existingIndex].version = builtIn.version
                        didChange = true
                    }
                } else {
                    // Convert a colliding user rule in place to the built-in definition.
                    updated[existingIndex].originalURLPattern = builtIn.originalURLPattern
                    updated[existingIndex].replacementURL = builtIn.replacementURL
                    updated[existingIndex].version = builtIn.version
                    updated[existingIndex].isBuiltIn = true
                    didChange = true
                }
            } else {
                toInsert.append(
                    URLRewriteRule(
                        id: UUID(),
                        name: builtIn.name,
                        originalURLPattern: builtIn.originalURLPattern,
                        replacementURL: builtIn.replacementURL,
                        version: builtIn.version,
                        isBuiltIn: true,
                        createdAt: timestamp
                    )
                )
            }
        }

        if !toInsert.isEmpty {
            updated.insert(contentsOf: toInsert, at: 0)
            didChange = true
        }

        if didChange {
            do {
                try persist(updated)
                rules = updated
            } catch {
                BgmURLRewrite.logger.e("Failed to persist synced built-in URL rewrite rules", error: error)
                // Keep synced state in memory even if disk write fails on startup.
                rules = updated
            }
        }
    }

    // MARK: - Helpers

    private func compiledRegex(for pattern: String) -> NSRegularExpression? {
        lock.lock()
        defer { lock.unlock() }

        if let cached = regexCache[pattern] {
            return cached
        }
        if invalidPatterns.contains(pattern) {
            return nil
        }
        do {
            let compiled = try NSRegularExpression(pattern: pattern)
            regexCache[pattern] = compiled
            return compiled
        } catch {
            invalidPatterns.insert(pattern)
            BgmURLRewrite.logger.w("Invalid URL rewrite regex pattern '\(pattern)': \(error.localizedDescription)")
            return nil
        }
    }

    private static func validateFields(
        name: String,
        pattern: String,
        version: Int
    ) throws {
        guard !name.isEmpty else {
            throw URLRewriteStoreError.emptyName
        }
        guard !pattern.isEmpty else {
            throw URLRewriteStoreError.emptyPattern
        }
        do {
            _ = try NSRegularExpression(pattern: pattern)
        } catch {
            throw URLRewriteStoreError.invalidPattern(error.localizedDescription)
        }
        guard version >= 0 else {
            throw URLRewriteStoreError.invalidVersion
        }
    }

    private func persist(_ rulesToSave: [URLRewriteRule]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(rulesToSave)
            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            throw URLRewriteStoreError.persistenceFailed(error.localizedDescription)
        }
    }

    private static func loadRules(from fileURL: URL, now: @Sendable () -> Date) -> [URLRewriteRule] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode([URLRewriteRule].self, from: data)
        } catch {
            BgmURLRewrite.logger.e("Failed to decode URL rewrite rules at \(fileURL.path)", error: error)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let stamp = formatter.string(from: now())
            let backupURL = fileURL.deletingLastPathComponent()
                .appendingPathComponent("url-rewrite-rules.corrupt-\(stamp).json", isDirectory: false)
            do {
                try FileManager.default.moveItem(at: fileURL, to: backupURL)
            } catch {
                BgmURLRewrite.logger.e("Failed to back up corrupt URL rewrite rules file", error: error)
            }
            return []
        }
    }

    private func notifyDidChange() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }
}
