// BgmSettings
// Remote app-update manifest model and version comparison.

import Foundation

/// A three-component app version (`major.minor.patch`).
public struct AppVersion: Comparable, Equatable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// Parses a version string such as `"6.0.1"`, `"6.1"`, or `"v6.0.1"`.
    ///
    /// Returns `nil` when the string is not a numeric `major[.minor[.patch]]` version.
    public init?(parsing raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        if let suffixIndex = trimmed.firstIndex(where: { $0 == "-" || $0 == "+" }) {
            trimmed = String(trimmed[..<suffixIndex])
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

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

/// Update manifest published on the remote server.
///
/// JSON shape (see `ServerConfig/app-update.json.example` in the repository):
/// ```json
/// {
///   "version": "6.1.0",
///   "build": 6020,
///   "releaseNotes": "1. 新增 xxx\n2. 修复 yyy",
///   "downloadURL": "https://example.com/bgm_downloader/BgmDownloader-6.1.0.ipa"
/// }
/// ```
public struct AppUpdateManifest: Equatable, Sendable, Decodable {
    /// Marketing version of the published build, e.g. `"6.1.0"`.
    public let version: String
    /// Build number of the published build. Optional; used only when `version` matches the installed one.
    public let build: Int?
    /// Free-form changelog shown in the update alert.
    public let releaseNotes: String?
    /// Page or package the user is sent to when accepting the update.
    public let downloadURL: URL

    public init(version: String, build: Int? = nil, releaseNotes: String? = nil, downloadURL: URL) {
        self.version = version
        self.build = build
        self.releaseNotes = releaseNotes
        self.downloadURL = downloadURL
    }

    /// Parsed `version`, or `nil` when the manifest carries an unparsable version string.
    public var parsedVersion: AppVersion? {
        AppVersion(parsing: version)
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case build
        case releaseNotes
        case downloadURL
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(String.self, forKey: .version)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !version.isEmpty, AppVersion(parsing: version) != nil else {
            throw DecodingError.dataCorruptedError(
                forKey: .version,
                in: container,
                debugDescription: "version 必须是非空的 major[.minor[.patch]] 字符串。"
            )
        }

        let downloadURL = try container.decode(URL.self, forKey: .downloadURL)
        guard let scheme = downloadURL.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw DecodingError.dataCorruptedError(
                forKey: .downloadURL,
                in: container,
                debugDescription: "downloadURL 必须是 http 或 https 链接。"
            )
        }

        let releaseNotes = try container.decodeIfPresent(String.self, forKey: .releaseNotes)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        self.version = version
        self.build = try container.decodeIfPresent(Int.self, forKey: .build)
        self.releaseNotes = (releaseNotes?.isEmpty ?? true) ? nil : releaseNotes
        self.downloadURL = downloadURL
    }
}

/// Outcome of comparing the installed app against a remote manifest.
public enum AppUpdateCheckResult: Equatable, Sendable {
    /// The installed app is the same as, or newer than, the published build.
    case upToDate(manifest: AppUpdateManifest)
    /// A newer build is published.
    case updateAvailable(manifest: AppUpdateManifest)

    public var manifest: AppUpdateManifest {
        switch self {
        case .upToDate(let manifest), .updateAvailable(let manifest):
            return manifest
        }
    }
}

/// Compares the installed version/build against a remote manifest.
///
/// An update is reported when the remote version is newer, or when the versions are equal
/// and the remote build number is greater than the installed one.
public func compareAppUpdate(
    manifest: AppUpdateManifest,
    currentVersion: AppVersion,
    currentBuild: Int?
) -> AppUpdateCheckResult {
    guard let remoteVersion = manifest.parsedVersion else {
        // Unparsable versions are rejected while decoding; treat anything else as up to date.
        return .upToDate(manifest: manifest)
    }
    if remoteVersion > currentVersion {
        return .updateAvailable(manifest: manifest)
    }
    if remoteVersion == currentVersion,
       let remoteBuild = manifest.build,
       let currentBuild,
       remoteBuild > currentBuild {
        return .updateAvailable(manifest: manifest)
    }
    return .upToDate(manifest: manifest)
}

/// Reads the installed marketing version and build number from a bundle.
enum InstalledAppVersion {
    static func versionString(in bundle: Bundle) -> String? {
        bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    static func buildString(in bundle: Bundle) -> String? {
        (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? NSNumber)?.stringValue
    }

    static func buildNumber(in bundle: Bundle) -> Int? {
        guard let raw = buildString(in: bundle) else { return nil }
        return Int(raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
