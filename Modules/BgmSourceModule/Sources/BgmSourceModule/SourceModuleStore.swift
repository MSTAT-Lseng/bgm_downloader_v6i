import BgmSourceParser
import Foundation

/// File-backed manager for installed search source `.zip` modules, priority ordering,
/// enable/disable state, and coordination with `SourceStorageRegistry`.
///
/// Layout on disk under `rootDirectoryURL`:
/// - `index.json`: ordered array of `InstalledSourceRecord`
/// - `Packages/<safe-packageName>.zip`: verified module `.zip` archive
/// - `Icons/<safe-packageName>.bin`: extracted local icon image bytes (when packaged inside the ZIP)
public actor SourceModuleStore {
    public static let defaultDirectoryURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("BgmDownloader/SourceModules", isDirectory: true)
    }()

    public let rootDirectoryURL: URL
    public let storageRegistry: SourceStorageRegistry
    private let currentParserVersion: SourceSemanticVersion
    private let now: @Sendable () -> Date

    private var indexFileURL: URL {
        rootDirectoryURL.appendingPathComponent("index.json", isDirectory: false)
    }

    private var packagesDirectoryURL: URL {
        rootDirectoryURL.appendingPathComponent("Packages", isDirectory: true)
    }

    private var iconsDirectoryURL: URL {
        rootDirectoryURL.appendingPathComponent("Icons", isDirectory: true)
    }

    public init(
        rootDirectoryURL: URL = SourceModuleStore.defaultDirectoryURL,
        storageRegistry: SourceStorageRegistry = .shared,
        currentParserVersion: SourceSemanticVersion = BgmSourceParser.semanticVersion,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.rootDirectoryURL = rootDirectoryURL
        self.storageRegistry = storageRegistry
        self.currentParserVersion = currentParserVersion
        self.now = now
    }

    // MARK: - Querying Installed Sources

    /// Lists installed search sources sorted by user-configured priority (`sortOrder` ascending).
    public func listSources(onlyEnabled: Bool = false) throws -> [InstalledSourceRecord] {
        let records = try loadNormalizedRecords()
        if onlyEnabled {
            return records.filter(\.isEnabled)
        }
        return records
    }

    /// Looks up an installed source by `packageName`.
    public func source(forPackageName packageName: String) throws -> InstalledSourceRecord? {
        try loadNormalizedRecords().first { $0.packageName == packageName }
    }

    /// Reads cached local icon bytes extracted during installation, or `nil` if the source has no local icon.
    public func localIconData(forPackageName packageName: String) throws -> Data? {
        guard let record = try source(forPackageName: packageName),
              let iconFileName = record.localIconFileName else {
            return nil
        }
        let url = iconsDirectoryURL.appendingPathComponent(iconFileName, isDirectory: false)
        return try? Data(contentsOf: url)
    }

    /// Returns the raw `.zip` bytes of the archive currently installed for `packageName`.
    ///
    /// Used by backup/export flows that must preserve the originally installed package byte-for-byte.
    public func installedArchiveData(forPackageName packageName: String) throws -> Data {
        guard let record = try source(forPackageName: packageName) else {
            throw SourceModuleError.sourceNotFound(packageName)
        }
        let zipURL = packagesDirectoryURL.appendingPathComponent(record.archiveFileName, isDirectory: false)
        do {
            return try Data(contentsOf: zipURL)
        } catch {
            throw SourceModuleError.fileReadFailed(error.localizedDescription)
        }
    }

    /// Loads and unpacks the `SourcePackage` for an installed `packageName`.
    public func loadPackage(
        forPackageName packageName: String,
        validateCompatibility: Bool = true,
        verifyCryptographicSignature: Bool = true
    ) throws -> SourcePackage {
        guard let record = try source(forPackageName: packageName) else {
            throw SourceModuleError.sourceNotFound(packageName)
        }
        let zipURL = packagesDirectoryURL.appendingPathComponent(record.archiveFileName, isDirectory: false)
        do {
            return try SourcePackage.load(
                fromZipURL: zipURL,
                currentParserVersion: currentParserVersion,
                validateCompatibility: validateCompatibility,
                verifyCryptographicSignature: verifyCryptographicSignature
            )
        } catch let parserError as SourceParserError {
            throw SourceModuleError.parserError(parserError)
        }
    }

    /// Instantiates a live `SourceParserSession` bound to the installed package and its shared `SourcePersistentStore`.
    public func makeSession(
        forPackageName packageName: String,
        httpTransport: SourceHTTPTransport = URLSessionSourceHTTPTransport(),
        runtimeConfiguration: SourceJSRuntimeConfiguration = SourceJSRuntimeConfiguration()
    ) throws -> SourceParserSession {
        let package = try loadPackage(forPackageName: packageName)
        do {
            return try SourceParserSession(
                package: package,
                storageRegistry: storageRegistry,
                httpTransport: httpTransport,
                runtimeConfiguration: runtimeConfiguration
            )
        } catch let parserError as SourceParserError {
            throw SourceModuleError.parserError(parserError)
        }
    }

    /// Instantiates `SourceParserSession`s for all currently enabled sources in user priority order.
    public func makeEnabledSessions(
        httpTransport: SourceHTTPTransport = URLSessionSourceHTTPTransport(),
        runtimeConfiguration: SourceJSRuntimeConfiguration = SourceJSRuntimeConfiguration()
    ) throws -> [(record: InstalledSourceRecord, session: SourceParserSession)] {
        let enabledRecords = try listSources(onlyEnabled: true)
        var sessions: [(record: InstalledSourceRecord, session: SourceParserSession)] = []
        sessions.reserveCapacity(enabledRecords.count)
        for record in enabledRecords {
            let session = try makeSession(
                forPackageName: record.packageName,
                httpTransport: httpTransport,
                runtimeConfiguration: runtimeConfiguration
            )
            sessions.append((record, session))
        }
        return sessions
    }

    // MARK: - Installing & Updating

    /// Installs a new `.zip` source package, or verifies and upgrades an existing one with the same `packageName`.
    @discardableResult
    public func installOrUpdate(zipData: Data) throws -> SourceInstallOutcome {
        let candidatePackage: SourcePackage
        do {
            candidatePackage = try SourcePackage.load(
                fromZipData: zipData,
                currentParserVersion: currentParserVersion,
                validateCompatibility: true,
                verifyCryptographicSignature: true
            )
        } catch let parserError as SourceParserError {
            BgmSourceModule.logger.e("Failed to load candidate source ZIP (\(zipData.count) bytes)", error: parserError)
            throw SourceModuleError.parserError(parserError)
        }

        let manifest = candidatePackage.manifest
        var records = try loadNormalizedRecords()
        let timestamp = now()
        let safeBaseName = Self.safeFileBaseName(for: manifest.packageName)
        let archiveFileName = "\(safeBaseName).zip"
        let iconFileName: String? = (candidatePackage.iconData != nil) ? "\(safeBaseName).icon" : nil

        if let existingIndex = records.firstIndex(where: { $0.packageName == manifest.packageName }) {
            let existingRecord = records[existingIndex]

            if manifest.versionCode <= existingRecord.versionCode {
                BgmSourceModule.logger.w(
                    "Skipping update for '\(manifest.packageName)': installed versionCode \(existingRecord.versionCode) >= candidate \(manifest.versionCode)"
                )
                throw SourceModuleError.alreadyInstalledSameOrNewer(
                    packageName: manifest.packageName,
                    installedVersionName: existingRecord.versionName,
                    installedVersionCode: existingRecord.versionCode,
                    candidateVersionCode: manifest.versionCode
                )
            }

            // Load currently installed package to verify publisher signature pinning & update authenticity.
            let existingZipURL = packagesDirectoryURL.appendingPathComponent(
                existingRecord.archiveFileName,
                isDirectory: false
            )
            let installedPackage: SourcePackage
            do {
                installedPackage = try SourcePackage.load(
                    fromZipURL: existingZipURL,
                    currentParserVersion: currentParserVersion,
                    validateCompatibility: false,
                    verifyCryptographicSignature: false
                )
                try SourceSignatureVerifier.verifyUpdate(from: installedPackage, to: candidatePackage)
            } catch let parserError as SourceParserError {
                throw SourceModuleError.parserError(parserError)
            }

            try writePackageArtifacts(
                zipData: zipData,
                archiveFileName: archiveFileName,
                iconData: candidatePackage.iconData,
                iconFileName: iconFileName,
                previousIconFileName: existingRecord.localIconFileName
            )

            let updatedRecord = Self.buildRecord(
                from: candidatePackage,
                archiveFileName: archiveFileName,
                localIconFileName: iconFileName,
                isEnabled: existingRecord.isEnabled,
                sortOrder: existingRecord.sortOrder,
                installedAt: existingRecord.installedAt,
                updatedAt: timestamp
            )
            records[existingIndex] = updatedRecord
            try saveRecords(records)
            BgmSourceModule.logger.i(
                "Updated source '\(updatedRecord.packageName)' from v\(existingRecord.versionName) to v\(updatedRecord.versionName)"
            )

            return .updated(
                previousVersionName: existingRecord.versionName,
                previousVersionCode: existingRecord.versionCode,
                record: updatedRecord
            )
        } else {
            try writePackageArtifacts(
                zipData: zipData,
                archiveFileName: archiveFileName,
                iconData: candidatePackage.iconData,
                iconFileName: iconFileName,
                previousIconFileName: nil
            )

            let newRecord = Self.buildRecord(
                from: candidatePackage,
                archiveFileName: archiveFileName,
                localIconFileName: iconFileName,
                isEnabled: true,
                sortOrder: records.count,
                installedAt: timestamp,
                updatedAt: timestamp
            )
            records.append(newRecord)
            try saveRecords(records)
            BgmSourceModule.logger.i(
                "Installed source '\(newRecord.packageName)' v\(newRecord.versionName) (versionCode=\(newRecord.versionCode))"
            )

            return .installed(newRecord)
        }
    }

    /// Reads a local `.zip` file (supporting security-scoped document picker URLs) and installs or updates it.
    @discardableResult
    public func installOrUpdate(fromLocalFileURL fileURL: URL) throws -> SourceInstallOutcome {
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
            throw SourceModuleError.fileReadFailed(error.localizedDescription)
        }
        return try installOrUpdate(zipData: data)
    }

    // MARK: - Enable, Reorder, Storage & Uninstall

    /// Enables or disables a search source module.
    @discardableResult
    public func setEnabled(_ isEnabled: Bool, forPackageName packageName: String) throws -> InstalledSourceRecord {
        var records = try loadNormalizedRecords()
        guard let index = records.firstIndex(where: { $0.packageName == packageName }) else {
            throw SourceModuleError.sourceNotFound(packageName)
        }
        records[index].isEnabled = isEnabled
        try saveRecords(records)
        BgmSourceModule.logger.i("Set source '\(packageName)' enabled=\(isEnabled)")
        return records[index]
    }

    /// Moves an installed source from `sourceIndex` to `destinationIndex` and persists the new priority order.
    @discardableResult
    public func moveSource(from sourceIndex: Int, to destinationIndex: Int) throws -> [InstalledSourceRecord] {
        var records = try loadNormalizedRecords()
        guard records.indices.contains(sourceIndex),
              destinationIndex >= 0,
              destinationIndex < records.count else {
            return records
        }
        if sourceIndex == destinationIndex {
            return records
        }

        let moved = records.remove(at: sourceIndex)
        records.insert(moved, at: destinationIndex)
        for idx in records.indices {
            records[idx].sortOrder = idx
        }
        try saveRecords(records)
        BgmSourceModule.logger.v("Reordered source '\(moved.packageName)' from index \(sourceIndex) to \(destinationIndex)")
        return records
    }

    /// Returns the number of persistent key-value items, non-expired cookies, and whether headless WebView authorization is recorded for `packageName`.
    public func storageUsage(forPackageName packageName: String) throws -> SourceStorageUsageSummary {
        guard try source(forPackageName: packageName) != nil else {
            throw SourceModuleError.sourceNotFound(packageName)
        }
        do {
            let persistentStore = try storageRegistry.store(forPackageName: packageName)
            return SourceStorageUsageSummary(
                keyCount: persistentStore.keys().count,
                cookieCount: persistentStore.cookies().count,
                hasHeadlessWebViewAuthorization: persistentStore.headlessWebViewAuthorization() != .notDetermined
            )
        } catch let parserError as SourceParserError {
            throw SourceModuleError.parserError(parserError)
        }
    }

    /// Clears all saved key-value entries, cookies, and headless WebView authorization for `packageName` while keeping the module installed.
    public func clearPersistentData(forPackageName packageName: String) throws {
        guard try source(forPackageName: packageName) != nil else {
            throw SourceModuleError.sourceNotFound(packageName)
        }
        do {
            let persistentStore = try storageRegistry.store(forPackageName: packageName)
            try persistentStore.clearValues()
            try persistentStore.clearCookies()
            try persistentStore.resetHeadlessWebViewAuthorization()
            BgmSourceModule.logger.i("Cleared persistent storage, cookies, and headless WebView authorization for source '\(packageName)'")
        } catch let parserError as SourceParserError {
            throw SourceModuleError.parserError(parserError)
        }
    }

    /// Uninstalls a search source module, deleting its `.zip` archive, cached icon, and persistent storage/cookies.
    @discardableResult
    public func uninstall(packageName: String) throws -> Bool {
        var records = try loadNormalizedRecords()
        guard let index = records.firstIndex(where: { $0.packageName == packageName }) else {
            return false
        }
        let removed = records.remove(at: index)
        for idx in records.indices {
            records[idx].sortOrder = idx
        }
        try saveRecords(records)

        let archiveURL = packagesDirectoryURL.appendingPathComponent(removed.archiveFileName, isDirectory: false)
        try? FileManager.default.removeItem(at: archiveURL)

        if let iconName = removed.localIconFileName {
            let iconURL = iconsDirectoryURL.appendingPathComponent(iconName, isDirectory: false)
            try? FileManager.default.removeItem(at: iconURL)
        }

        try? storageRegistry.removeStorage(forPackageName: packageName)
        BgmSourceModule.logger.i("Uninstalled source '\(packageName)'")
        return true
    }

    // MARK: - Private Disk Helpers

    private func loadNormalizedRecords() throws -> [InstalledSourceRecord] {
        guard FileManager.default.fileExists(atPath: indexFileURL.path) else {
            return []
        }
        let data: Data
        do {
            data = try Data(contentsOf: indexFileURL)
        } catch {
            throw SourceModuleError.persistenceFailed(error.localizedDescription)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded: [InstalledSourceRecord]
        do {
            decoded = try decoder.decode([InstalledSourceRecord].self, from: data)
        } catch {
            BgmSourceModule.logger.e("Source module index file is corrupted at \(indexFileURL.path)", error: error)
            throw SourceModuleError.persistenceFailed("索引文件已损坏：\(error.localizedDescription)")
        }

        var sorted = decoded.sorted {
            if $0.sortOrder != $1.sortOrder {
                return $0.sortOrder < $1.sortOrder
            }
            return $0.installedAt < $1.installedAt
        }
        for idx in sorted.indices {
            sorted[idx].sortOrder = idx
        }
        return sorted
    }

    private func saveRecords(_ records: [InstalledSourceRecord]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601

        let data: Data
        do {
            data = try encoder.encode(records)
        } catch {
            throw SourceModuleError.persistenceFailed(error.localizedDescription)
        }

        do {
            try FileManager.default.createDirectory(
                at: rootDirectoryURL,
                withIntermediateDirectories: true
            )
            try data.write(to: indexFileURL, options: .atomic)
        } catch {
            throw SourceModuleError.persistenceFailed(error.localizedDescription)
        }
    }

    private func writePackageArtifacts(
        zipData: Data,
        archiveFileName: String,
        iconData: Data?,
        iconFileName: String?,
        previousIconFileName: String?
    ) throws {
        do {
            try FileManager.default.createDirectory(at: packagesDirectoryURL, withIntermediateDirectories: true)
            let zipDest = packagesDirectoryURL.appendingPathComponent(archiveFileName, isDirectory: false)
            try zipData.write(to: zipDest, options: .atomic)

            if let iconData, let iconFileName {
                try FileManager.default.createDirectory(at: iconsDirectoryURL, withIntermediateDirectories: true)
                let iconDest = iconsDirectoryURL.appendingPathComponent(iconFileName, isDirectory: false)
                try iconData.write(to: iconDest, options: .atomic)
            } else if let previousIconFileName {
                let oldIconURL = iconsDirectoryURL.appendingPathComponent(previousIconFileName, isDirectory: false)
                try? FileManager.default.removeItem(at: oldIconURL)
            }
        } catch {
            throw SourceModuleError.persistenceFailed(error.localizedDescription)
        }
    }

    private static func buildRecord(
        from package: SourcePackage,
        archiveFileName: String,
        localIconFileName: String?,
        isEnabled: Bool,
        sortOrder: Int,
        installedAt: Date,
        updatedAt: Date
    ) -> InstalledSourceRecord {
        let manifest = package.manifest
        let (sigMode, sigSummary) = summarizeSignature(manifest.signature)

        return InstalledSourceRecord(
            packageName: manifest.packageName,
            name: manifest.name,
            versionName: manifest.versionName,
            versionCode: manifest.versionCode,
            compatibleParserVersion: manifest.compatibleParserVersion,
            description: manifest.description,
            developer: manifest.developer,
            signatureMode: sigMode,
            signatureSummary: sigSummary,
            updateURL: manifest.updateURL,
            developerURL: manifest.developerURL,
            homepageURL: manifest.homepageURL,
            remoteIconURL: package.remoteIconURL,
            capabilities: SourceCapabilitySummary(manifest: manifest),
            archiveFileName: archiveFileName,
            localIconFileName: localIconFileName,
            isEnabled: isEnabled,
            sortOrder: sortOrder,
            installedAt: installedAt,
            updatedAt: updatedAt
        )
    }

    private static func summarizeSignature(_ info: SourceSignatureInfo?) -> (SourceSignatureMode, String?) {
        guard let info else {
            return (.unsigned, nil)
        }
        switch info {
        case .token(let token):
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            let summary = trimmed.count > 28 ? "\(trimmed.prefix(12))…\(trimmed.suffix(8))" : trimmed
            return (.token, summary)
        case .ed25519(let pubKey, _):
            let cleaned = pubKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let summary = cleaned.count > 28 ? "\(cleaned.prefix(12))…\(cleaned.suffix(8))" : cleaned
            return (.ed25519, summary)
        }
    }

    private static func safeFileBaseName(for packageName: String) -> String {
        packageName
            .unicodeScalars
            .map { scalar -> String in
                if CharacterSet.alphanumerics.contains(scalar) || scalar == "." || scalar == "_" || scalar == "-" {
                    return String(scalar)
                }
                return "_"
            }
            .joined()
    }
}
