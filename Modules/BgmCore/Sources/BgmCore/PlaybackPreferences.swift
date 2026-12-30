// BgmCore
// Persisted preferences for native player gestures.

import Foundation

/// Selectable temporary playback rates while long-pressing the video surface.
public enum LongPressPlaybackRate: Float, CaseIterable, Sendable, Equatable {
    case x1_5 = 1.5
    case x2 = 2.0
    case x3 = 3.0

    public static let defaultRate: Self = .x2

    public var displayTitle: String {
        switch self {
        case .x1_5: return "1.5 倍"
        case .x2: return "2 倍"
        case .x3: return "3 倍"
        }
    }
}

/// Selectable seek step durations when double-tapping the video surface.
public enum DoubleTapSeekDuration: Int, CaseIterable, Sendable, Equatable {
    case seconds10 = 10
    case seconds20 = 20
    case seconds30 = 30
    case seconds45 = 45
    case seconds90 = 90

    public static let defaultDuration: Self = .seconds10

    public var timeInterval: TimeInterval {
        TimeInterval(rawValue)
    }

    public var displayTitle: String {
        "\(rawValue) 秒"
    }
}

/// Selectable maximum number of videos downloaded concurrently.
public enum ConcurrentDownloadLimit: Int, CaseIterable, Sendable, Equatable {
    case one = 1
    case three = 3
    case five = 5

    public static let defaultLimit: Self = .three

    public var displayTitle: String {
        "\(rawValue) 个"
    }
}

/// Stores user-configurable player gesture and download preferences in `UserDefaults`.
public final class PlaybackPreferences: @unchecked Sendable {
    public static let shared = PlaybackPreferences(defaults: .standard)
    public static let didChangeNotification = Notification.Name("BgmCore.PlaybackPreferences.didChange")

    private static let longPressRateKey = "BgmCore.playback.longPressRate"
    private static let doubleTapSeekSecondsKey = "BgmCore.playback.doubleTapSeekSeconds"
    private static let maxConcurrentDownloadsKey = "BgmCore.download.maxConcurrentDownloads"

    private let defaults: UserDefaults
    private let notificationCenter: NotificationCenter

    public init(
        defaults: UserDefaults = .standard,
        notificationCenter: NotificationCenter = .default
    ) {
        self.defaults = defaults
        self.notificationCenter = notificationCenter
    }

    /// Temporary playback rate used when long-pressing the video. Defaults to `2 倍`.
    public var longPressPlaybackRate: LongPressPlaybackRate {
        guard let rawValue = (defaults.object(forKey: Self.longPressRateKey) as? NSNumber)?.floatValue else {
            return .defaultRate
        }
        return LongPressPlaybackRate(rawValue: rawValue) ?? .defaultRate
    }

    public func setLongPressPlaybackRate(_ rate: LongPressPlaybackRate) {
        defaults.set(rate.rawValue, forKey: Self.longPressRateKey)
        notificationCenter.post(name: Self.didChangeNotification, object: self)
    }

    /// Seek duration used when double-tapping the video sides. Defaults to `10 秒`.
    public var doubleTapSeekDuration: DoubleTapSeekDuration {
        guard let rawValue = (defaults.object(forKey: Self.doubleTapSeekSecondsKey) as? NSNumber)?.intValue else {
            return .defaultDuration
        }
        return DoubleTapSeekDuration(rawValue: rawValue) ?? .defaultDuration
    }

    public func setDoubleTapSeekDuration(_ duration: DoubleTapSeekDuration) {
        defaults.set(duration.rawValue, forKey: Self.doubleTapSeekSecondsKey)
        notificationCenter.post(name: Self.didChangeNotification, object: self)
    }

    /// Maximum number of videos allowed to download simultaneously. Defaults to `3 个`.
    public var maxConcurrentDownloads: ConcurrentDownloadLimit {
        guard let rawValue = (defaults.object(forKey: Self.maxConcurrentDownloadsKey) as? NSNumber)?.intValue else {
            return .defaultLimit
        }
        return ConcurrentDownloadLimit(rawValue: rawValue) ?? .defaultLimit
    }

    public func setMaxConcurrentDownloads(_ limit: ConcurrentDownloadLimit) {
        defaults.set(limit.rawValue, forKey: Self.maxConcurrentDownloadsKey)
        notificationCenter.post(name: Self.didChangeNotification, object: self)
    }
}
