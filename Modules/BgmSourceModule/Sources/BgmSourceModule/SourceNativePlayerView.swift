#if canImport(UIKit)
import Foundation
import SourcePlayerBridge
import UIKit

/// Native playback controls backed by FSPlayer's FFmpeg engine.
final class SourceNativePlayerView: UIView {
    var onFailure: ((String, String?) -> Void)?
    var onRetry: (() -> Void)?
    var onOpenInBrowser: (() -> Void)?

    private let host = BGMSourcePlayerHost(frame: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        host.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.topAnchor.constraint(equalTo: topAnchor),
            host.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        host.failureHandler = { [weak self] message, errorCode in
            self?.onFailure?(message, errorCode)
        }
        host.retryHandler = { [weak self] in
            self?.onRetry?()
        }
        host.openInBrowserHandler = { [weak self] in
            self?.onOpenInBrowser?()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func play(url: URL, headers: [String: String], cookies: [HTTPCookie], title: String) {
        host.play(url: url, headers: headers, cookies: cookies, title: title)
    }

    func pause() {
        host.pause()
    }

    func stop() {
        host.stop()
    }

    func showStatus(
        _ message: String?,
        image: UIImage? = nil,
        loading: Bool,
        canRetry: Bool,
        canOpenInBrowser: Bool = false
    ) {
        host.setStatus(
            message,
            image: image,
            loading: loading,
            canRetry: canRetry,
            canOpenInBrowser: canOpenInBrowser
        )
    }

    func setVisible(_ visible: Bool) {
        host.setVisible(visible)
    }

    func setFullScreen(_ fullScreen: Bool, animated: Bool) {
        host.setFullScreen(fullScreen, animated: animated)
    }
}

public enum SourceNativePlayerOrientation {
    /// Used by AppDelegate while the native player's fullscreen controller is presented.
    public static func supportedInterfaceOrientations(for window: UIWindow?) -> UIInterfaceOrientationMask? {
        let orientations = BGMSourcePlayerHost.playerOrientations(for: window)
        return orientations.isEmpty ? nil : orientations
    }
}
#endif
