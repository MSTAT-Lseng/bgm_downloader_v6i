import Foundation

/// A compatible update retained between the launch check and user confirmation.
public struct SourceLaunchUpdate: Sendable {
    public let installed: InstalledSourceRecord
    public let manifest: SourceRemoteUpdateManifest
}

extension SourceUpdateClient {
    /// Check a sample of the installed sources, including disabled sources.
    public func checkForLaunchUpdates(among installed: [InstalledSourceRecord]) async -> [SourceLaunchUpdate] {
        let sample = installed.filter { $0.updateURL != nil }.shuffled().prefix(5)
        return await withTaskGroup(of: SourceLaunchUpdate?.self) { group in
            for record in sample {
                group.addTask {
                    do {
                        let result = try await self.checkForUpdate(for: record)
                        if case .updateAvailable(_, let manifest) = result {
                            return SourceLaunchUpdate(installed: record, manifest: manifest)
                        }
                    } catch {
                        BgmSourceModule.logger.e("Launch check failed for '\(record.packageName)'", error: error)
                    }
                    return nil
                }
            }

            var updates: [SourceLaunchUpdate] = []
            for await update in group {
                if let update { updates.append(update) }
            }
            return updates.sorted { $0.installed.sortOrder < $1.installed.sortOrder }
        }
    }

    /// Apply confirmed updates one archive at a time to bound memory use.
    public func performLaunchUpdates(
        _ updates: [SourceLaunchUpdate],
        in store: SourceModuleStore
    ) async -> [InstalledSourceRecord] {
        var updated: [InstalledSourceRecord] = []
        for update in updates {
            guard !Task.isCancelled else { break }
            let packageName = update.installed.packageName
            do {
                let outcome = try await performUpdate(for: packageName, using: update.manifest, in: store)
                updated.append(outcome.record)
            } catch {
                BgmSourceModule.logger.e("Silent update failed for '\(packageName)'", error: error)
            }
        }
        return updated
    }
}
