// BgmImportExport
// Builds and imports the import/export archive containing favorites, search sources, and URL rewrite rules.

import BgmCore
import BgmFavorite
import BgmSourceModule
import BgmURLRewrite
import Foundation

/// Builds an import/export `.zip` archive and merges such an archive back into the local stores.
///
/// Archive layout:
/// ```
/// import-export.json          manifest (format version, favorites path, source descriptors, URL rewrite path, playback preferences path)
/// favorites/favorites.json    JSON array of FavoriteEntry (same schema as the local store)
/// sources/<package>.zip       byte-identical copies of the installed source packages
/// url-rewrite/rules.json      JSON array of URLRewriteRule (same schema as the local store)
/// playback/preferences.json   exported PlaybackPreferences (long-press speed and double-tap seek duration)
/// ```
/// The archive can be unpacked and each part imported separately: `favorites/favorites.json`,
/// every `sources/*.zip`, `url-rewrite/rules.json`, and `playback/preferences.json` are accepted
/// as standalone import payloads.
public actor ImportExportService {
    private let favoriteStore: FavoriteStore
    private let sourceModuleStore: SourceModuleStore
    private let urlRewriteStore: URLRewriteStore
    private let playbackPreferences: PlaybackPreferences
    private let now: @Sendable () -> Date

    public init(
        favoriteStore: FavoriteStore = FavoriteStore(),
        sourceModuleStore: SourceModuleStore = SourceModuleStore(),
        urlRewriteStore: URLRewriteStore = .shared,
        playbackPreferences: PlaybackPreferences = .shared,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.favoriteStore = favoriteStore
        self.sourceModuleStore = sourceModuleStore
        self.urlRewriteStore = urlRewriteStore
        self.playbackPreferences = playbackPreferences
        self.now = now
    }

    // MARK: - Export

    /// Writes an import/export archive into `directoryURL` and returns its file URL.
    ///
    /// The favorites section is omitted when the local collection is empty; a source whose
    /// archive cannot be read aborts the export so no silently incomplete archive is produced.
    public func exportArchive(
        to directoryURL: URL = FileManager.default.temporaryDirectory
    ) async throws -> URL {
        let timestamp = now()
        var entries: [ImportExportZipEntry] = []

        let favorites = try await favoriteStore.listFavorites()
        var favoritesPath: String?
        if !favorites.isEmpty {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let payload: Data
            do {
                payload = try encoder.encode(favorites)
            } catch {
                throw ImportExportError.exportFailed("收藏数据编码失败：\(error.localizedDescription)")
            }
            favoritesPath = ImportExportFormat.defaultFavoritesPath
            entries.append(ImportExportZipEntry(path: ImportExportFormat.defaultFavoritesPath, data: payload))
        }

        let records = try await sourceModuleStore.listSources()
        var descriptors: [ExportedSourceDescriptor] = []
        var usedArchiveNames = Set<String>()
        for record in records {
            let archiveData = try await sourceModuleStore.installedArchiveData(forPackageName: record.packageName)
            let archiveName = Self.uniqueArchiveFileName(
                preferred: record.archiveFileName,
                packageName: record.packageName,
                used: &usedArchiveNames
            )
            let path = "\(ImportExportFormat.sourcesDirectoryName)/\(archiveName)"
            entries.append(ImportExportZipEntry(path: path, data: archiveData))
            descriptors.append(
                ExportedSourceDescriptor(
                    packageName: record.packageName,
                    name: record.name,
                    versionName: record.versionName,
                    versionCode: record.versionCode,
                    archiveFile: path,
                    isEnabled: record.isEnabled,
                    sortOrder: record.sortOrder
                )
            )
        }

        let urlRewriteRules = urlRewriteStore.listRules()
        var urlRewritePath: String?
        if !urlRewriteRules.isEmpty {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let payload: Data
            do {
                payload = try encoder.encode(urlRewriteRules)
            } catch {
                throw ImportExportError.exportFailed("URL 重写规则编码失败：\(error.localizedDescription)")
            }
            urlRewritePath = ImportExportFormat.defaultURLRewritePath
            entries.append(ImportExportZipEntry(path: ImportExportFormat.defaultURLRewritePath, data: payload))
        }

        let exportedPlayback = ExportedPlaybackPreferences(
            longPressPlaybackRate: playbackPreferences.longPressPlaybackRate.rawValue,
            doubleTapSeekSeconds: playbackPreferences.doubleTapSeekDuration.rawValue,
            maxConcurrentDownloads: playbackPreferences.maxConcurrentDownloads.rawValue
        )
        let playbackEncoder = JSONEncoder()
        playbackEncoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let playbackPayload: Data
        do {
            playbackPayload = try playbackEncoder.encode(exportedPlayback)
        } catch {
            throw ImportExportError.exportFailed("播放与下载设置编码失败：\(error.localizedDescription)")
        }
        let playbackPreferencesPath = ImportExportFormat.defaultPlaybackPreferencesPath
        entries.append(ImportExportZipEntry(path: playbackPreferencesPath, data: playbackPayload))

        let manifest = ImportExportManifest(
            exportedAt: timestamp,
            favoritesFile: favoritesPath,
            sources: descriptors,
            urlRewriteFile: urlRewritePath,
            playbackPreferencesFile: playbackPreferencesPath
        )
        let manifestEncoder = JSONEncoder()
        manifestEncoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        manifestEncoder.dateEncodingStrategy = .iso8601
        let manifestData: Data
        do {
            manifestData = try manifestEncoder.encode(manifest)
        } catch {
            throw ImportExportError.exportFailed("清单编码失败：\(error.localizedDescription)")
        }
        entries.insert(
            ImportExportZipEntry(path: ImportExportFormat.manifestFileName, data: manifestData),
            at: 0
        )

        let archiveData = try ImportExportZip.makeArchive(entries: entries, modificationDate: timestamp)

        let fileName = "\(Self.fileNamePrefix)-\(Self.fileNameStamp(for: timestamp)).zip"
        let destinationURL = directoryURL.appendingPathComponent(fileName, isDirectory: false)
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try archiveData.write(to: destinationURL, options: .atomic)
        } catch {
            throw ImportExportError.exportFailed(error.localizedDescription)
        }

        BgmImportExport.logger.i(
            "Exported archive \(fileName) (favorites=\(favorites.count), sources=\(descriptors.count), urlRewrite=\(urlRewriteRules.count), playbackRate=\(exportedPlayback.longPressPlaybackRate), doubleTapSeekSeconds=\(exportedPlayback.doubleTapSeekSeconds), maxConcurrentDownloads=\(exportedPlayback.maxConcurrentDownloads ?? -1), bytes=\(archiveData.count))"
        )
        return destinationURL
    }

    // MARK: - Import

    /// Imports the payload at `fileURL`.
    ///
    /// Accepts a full import/export archive, a standalone `favorites.json`, a standalone
    /// search source `.zip` package, a standalone URL rewrite `rules.json`, or a standalone
    /// playback `preferences.json`. Failures of individual sections or sources are reported in
    /// the returned result instead of aborting the whole import.
    public func importPayload(from fileURL: URL) async throws -> ImportExportResult {
        let didStartAccessing = fileURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                fileURL.stopAccessingSecurityScopedResource()
            }
        }

        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw ImportExportError.fileReadFailed(error.localizedDescription)
        }

        let displayName = fileURL.lastPathComponent

        // A plain favorites file is not an archive, so try it first and only fall back to ZIP parsing.
        if let entries = decodeFavorites(from: data) {
            let favorites = await importFavorites(entries)
            return ImportExportResult(payloadKind: .favoritesFile, favorites: favorites, sources: [])
        }

        if let rules = decodeURLRewriteRules(from: data) {
            let outcome = importURLRewriteRules(rules)
            return ImportExportResult(
                payloadKind: .urlRewriteRulesFile,
                favorites: .notPresent,
                sources: [],
                urlRewrite: outcome
            )
        }

        if let preferencesPayload = decodePlaybackPreferences(from: data) {
            let outcome = importPlaybackPreferences(preferencesPayload)
            return ImportExportResult(
                payloadKind: .playbackPreferencesFile,
                favorites: .notPresent,
                sources: [],
                playbackPreferences: outcome
            )
        }

        if ImportExportZip.looksLikeArchive(data) {
            if let files = try? ImportExportZip.readArchive(data: data),
               let manifestPath = ImportExportZip.locateManifestPath(
                   in: files,
                   manifestFileName: ImportExportFormat.manifestFileName
               ) {
                return await importFullArchive(files: files, manifestPath: manifestPath)
            }
            // Not an import/export archive: hand the raw bytes to the source module store, which
            // reports a precise error when the package itself is unreadable.
            return await importStandaloneSourceArchive(data: data)
        }

        throw ImportExportError.unsupportedPayload(displayName)
    }

    // MARK: - Full archive

    private func importFullArchive(files: [String: Data], manifestPath: String) async -> ImportExportResult {
        let manifest: ImportExportManifest
        do {
            manifest = try decodeManifest(from: files[manifestPath])
        } catch {
            // Without a readable manifest the archive contents cannot be interpreted.
            BgmImportExport.logger.e("Failed to decode import/export manifest at \(manifestPath)", error: error)
            return ImportExportResult(
                payloadKind: .fullArchive,
                favorites: .failed(error.localizedDescription),
                sources: []
            )
        }

        let rootPrefix = String(manifestPath.dropLast(ImportExportFormat.manifestFileName.count))

        let favoritesOutcome: FavoritesImportOutcome
        if let favoritesFile = manifest.favoritesFile {
            let normalized = Self.normalizeArchivePath(favoritesFile)
            if let payload = files[rootPrefix + normalized] {
                if let entries = decodeFavorites(from: payload) {
                    favoritesOutcome = await importFavorites(entries)
                } else {
                    favoritesOutcome = .failed("收藏文件内容无效，已跳过收藏导入。")
                }
            } else {
                favoritesOutcome = .failed("压缩包内缺少收藏文件“\(normalized)”。")
            }
        } else {
            favoritesOutcome = .notPresent
        }

        var sourceOutcomes: [SourceImportOutcome] = []
        var importedDescriptors: [ExportedSourceDescriptor] = []
        for descriptor in manifest.sources {
            let normalized = Self.normalizeArchivePath(descriptor.archiveFile)
            guard let payload = files[rootPrefix + normalized] else {
                sourceOutcomes.append(.failed(name: descriptor.name, message: "压缩包内缺少搜索源文件“\(normalized)”。"))
                continue
            }
            let outcome = await importSourceArchive(data: payload, descriptor: descriptor)
            sourceOutcomes.append(outcome)
            switch outcome {
            case .installed, .updated:
                importedDescriptors.append(descriptor)
            case .skippedUpToDate, .failed:
                break
            }
        }

        if !importedDescriptors.isEmpty {
            await applyExportedSourceState(importedDescriptors)
        }

        let urlRewriteOutcome: URLRewriteImportOutcome
        if let urlRewriteFile = manifest.urlRewriteFile {
            let normalized = Self.normalizeArchivePath(urlRewriteFile)
            if let payload = files[rootPrefix + normalized] {
                if let rules = decodeURLRewriteRules(from: payload) {
                    urlRewriteOutcome = importURLRewriteRules(rules)
                } else {
                    urlRewriteOutcome = .failed("URL 重写文件内容无效，已跳过。")
                }
            } else {
                urlRewriteOutcome = .failed("压缩包内缺少 URL 重写文件“\(normalized)”。")
            }
        } else {
            urlRewriteOutcome = .notPresent
        }

        let playbackOutcome: PlaybackPreferencesImportOutcome
        if let playbackFile = manifest.playbackPreferencesFile {
            let normalized = Self.normalizeArchivePath(playbackFile)
            if let payload = files[rootPrefix + normalized] {
                if let preferences = decodePlaybackPreferences(from: payload) {
                    playbackOutcome = importPlaybackPreferences(preferences)
                } else {
                    playbackOutcome = .failed("播放设置文件内容无效，已跳过。")
                }
            } else {
                playbackOutcome = .failed("压缩包内缺少播放设置文件“\(normalized)”。")
            }
        } else {
            playbackOutcome = .notPresent
        }

        BgmImportExport.logger.i(
            "Imported archive (favorites=\(favoritesOutcome), sources=\(sourceOutcomes.count), failures=\(sourceOutcomes.filter(\.isFailure).count), urlRewrite=\(urlRewriteOutcome), playbackPreferences=\(playbackOutcome))"
        )
        return ImportExportResult(
            payloadKind: .fullArchive,
            favorites: favoritesOutcome,
            sources: sourceOutcomes,
            urlRewrite: urlRewriteOutcome,
            playbackPreferences: playbackOutcome
        )
    }

    // MARK: - Favorites

    private func decodeFavorites(from data: Data) -> [FavoriteEntry]? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode([FavoriteEntry].self, from: data)
        } catch {
            return nil
        }
    }

    private func importFavorites(_ entries: [FavoriteEntry]) async -> FavoritesImportOutcome {
        do {
            let summary = try await favoriteStore.importFavorites(entries)
            return .imported(summary)
        } catch {
            BgmImportExport.logger.e("Failed to import \(entries.count) favorite entries", error: error)
            return .failed(error.localizedDescription)
        }
    }

    // MARK: - Search sources

    private func importStandaloneSourceArchive(data: Data) async -> ImportExportResult {
        let outcome = await importSourceArchive(data: data, descriptor: nil)
        return ImportExportResult(payloadKind: .searchSourceArchive, favorites: .notPresent, sources: [outcome])
    }

    /// Installs or upgrades one search source package.
    ///
    /// `SourceModuleStore.installOrUpdate(zipData:)` already enforces the required rules:
    /// a same-or-newer installed version is rejected without importing, a newer candidate is
    /// verified against the installed publisher identity (pinning) before replacing it, and an
    /// unknown package is validated and installed.
    private func importSourceArchive(
        data: Data,
        descriptor: ExportedSourceDescriptor?
    ) async -> SourceImportOutcome {
        let fallbackName = descriptor?.name ?? "搜索源"
        do {
            let outcome = try await sourceModuleStore.installOrUpdate(zipData: data)
            switch outcome {
            case .installed(let record):
                return .installed(name: record.name, versionName: record.versionName)
            case .updated(let previousVersionName, _, let record):
                return .updated(
                    name: record.name,
                    previousVersionName: previousVersionName,
                    versionName: record.versionName
                )
            }
        } catch let error as SourceModuleError {
            switch error {
            case .alreadyInstalledSameOrNewer(let packageName, let installedVersionName, let installedVersionCode, let candidateVersionCode):
                let displayName = descriptor?.name ?? packageName
                return .skippedUpToDate(
                    name: displayName,
                    installedVersionName: installedVersionName,
                    installedVersionCode: installedVersionCode,
                    candidateVersionName: descriptor?.versionName,
                    candidateVersionCode: candidateVersionCode
                )
            default:
                BgmImportExport.logger.e("Failed to import search source \(fallbackName)", error: error)
                return .failed(name: fallbackName, message: error.localizedDescription)
            }
        } catch {
            BgmImportExport.logger.e("Failed to import search source \(fallbackName)", error: error)
            return .failed(name: fallbackName, message: error.localizedDescription)
        }
    }

    /// Restores the exported enable state and priority order for the sources that were imported.
    ///
    /// Only the slots currently occupied by imported sources are reordered, so sources that were
    /// already installed and not part of this import keep their positions. Within those slots the
    /// exported relative order is restored.
    private func applyExportedSourceState(_ descriptors: [ExportedSourceDescriptor]) async {
        for descriptor in descriptors {
            do {
                try await sourceModuleStore.setEnabled(descriptor.isEnabled, forPackageName: descriptor.packageName)
            } catch {
                BgmImportExport.logger.w(
                    "Failed to restore enabled state for \(descriptor.packageName): \(error.localizedDescription)"
                )
            }
        }

        let ordered = descriptors.sorted {
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            return $0.packageName < $1.packageName
        }
        do {
            let current = try await sourceModuleStore.listSources()
            let importedNames = Set(ordered.map(\.packageName))
            let slots = current.indices.filter { importedNames.contains(current[$0].packageName) }
            let desiredByName = current.filter { importedNames.contains($0.packageName) }
            var desired = current
            for (slot, descriptor) in zip(slots, ordered) {
                guard let record = desiredByName.first(where: { $0.packageName == descriptor.packageName }) else {
                    continue
                }
                desired[slot] = record
            }

            // The store only exposes single moves, so replay the desired order one position at a time.
            for (targetIndex, record) in desired.enumerated() {
                let live = try await sourceModuleStore.listSources()
                guard let currentIndex = live.firstIndex(where: { $0.packageName == record.packageName }),
                      currentIndex != targetIndex else { continue }
                _ = try await sourceModuleStore.moveSource(from: currentIndex, to: targetIndex)
            }
        } catch {
            BgmImportExport.logger.w("Failed to restore exported source order: \(error.localizedDescription)")
        }
    }

    // MARK: - URL rewrite rules

    private func decodeURLRewriteRules(from data: Data) -> [URLRewriteRule]? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode([URLRewriteRule].self, from: data)
        } catch {
            return nil
        }
    }

    private func importURLRewriteRules(_ rules: [URLRewriteRule]) -> URLRewriteImportOutcome {
        do {
            let summary = try urlRewriteStore.importRules(rules)
            return .imported(summary)
        } catch {
            BgmImportExport.logger.e("Failed to import \(rules.count) URL rewrite rules", error: error)
            return .failed(error.localizedDescription)
        }
    }

    // MARK: - Playback preferences

    private func decodePlaybackPreferences(from data: Data) -> ExportedPlaybackPreferences? {
        do {
            return try JSONDecoder().decode(ExportedPlaybackPreferences.self, from: data)
        } catch {
            return nil
        }
    }

    private func importPlaybackPreferences(_ payload: ExportedPlaybackPreferences) -> PlaybackPreferencesImportOutcome {
        guard let rate = LongPressPlaybackRate(rawValue: payload.longPressPlaybackRate),
              let duration = DoubleTapSeekDuration(rawValue: payload.doubleTapSeekSeconds) else {
            return .failed("播放与下载设置包含不支持的选项值，已跳过。")
        }

        let importedLimit: ConcurrentDownloadLimit?
        if let rawLimit = payload.maxConcurrentDownloads {
            guard let parsedLimit = ConcurrentDownloadLimit(rawValue: rawLimit) else {
                return .failed("播放与下载设置包含不支持的选项值，已跳过。")
            }
            importedLimit = parsedLimit
        } else {
            importedLimit = nil
        }

        let currentRate = playbackPreferences.longPressPlaybackRate
        let currentDuration = playbackPreferences.doubleTapSeekDuration
        let currentLimit = playbackPreferences.maxConcurrentDownloads
        if rate != currentRate {
            playbackPreferences.setLongPressPlaybackRate(rate)
        }
        if duration != currentDuration {
            playbackPreferences.setDoubleTapSeekDuration(duration)
        }
        if let importedLimit, importedLimit != currentLimit {
            playbackPreferences.setMaxConcurrentDownloads(importedLimit)
        }
        let didChangeLimit = importedLimit.map { $0 != currentLimit } ?? false
        return .imported(
            PlaybackPreferencesImportSummary(
                longPressPlaybackRate: rate,
                doubleTapSeekDuration: duration,
                maxConcurrentDownloads: importedLimit,
                didChange: rate != currentRate || duration != currentDuration || didChangeLimit
            )
        )
    }

    // MARK: - Helpers

    private func decodeManifest(from data: Data?) throws -> ImportExportManifest {
        guard let data else {
            throw ImportExportError.malformedManifest("缺少清单文件。")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest: ImportExportManifest
        do {
            manifest = try decoder.decode(ImportExportManifest.self, from: data)
        } catch {
            throw ImportExportError.malformedManifest(error.localizedDescription)
        }
        guard manifest.formatVersion == ImportExportFormat.currentVersion else {
            throw ImportExportError.unsupportedFormatVersion(manifest.formatVersion)
        }
        return manifest
    }

    private static func normalizeArchivePath(_ rawPath: String) -> String {
        rawPath
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/", omittingEmptySubsequences: true)
            .filter { $0 != "." }
            .map(String.init)
            .joined(separator: "/")
    }

    private static func uniqueArchiveFileName(
        preferred: String,
        packageName: String,
        used: inout Set<String>
    ) -> String {
        let sanitized = preferred
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
        let base = sanitized.isEmpty ? "\(packageName).zip" : sanitized
        guard used.contains(base) else {
            used.insert(base)
            return base
        }
        var suffix = 2
        while true {
            let candidate = "\(packageName)-\(suffix).zip"
            if !used.contains(candidate) {
                used.insert(candidate)
                return candidate
            }
            suffix += 1
        }
    }

    private static let fileNamePrefix = "番剧下载"

    private static func fileNameStamp(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "\(formatter.string(from: date))-\(UUID().uuidString.prefix(8))"
    }
}
