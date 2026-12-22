// BgmSourceModule
// Frame-eased progress bar for WKWebView loading.

#if canImport(UIKit) && canImport(WebKit)
import UIKit

/// Progress bar that eases toward `WKWebView.estimatedProgress` instead of snapping to it.
///
/// `estimatedProgress` only reports a few coarse steps, so assigning it straight to
/// `UIProgressView.progress` makes the bar jump. This moves the displayed value a little on
/// every frame, never backwards within a single navigation, and fades out once the load ends.
final class WebViewProgressBar {
    /// Weak bridge so the display link does not retain the bar.
    private final class DisplayLinkProxy {
        weak var target: WebViewProgressBar?

        @objc func handle(_ link: CADisplayLink) {
            target?.step(link)
        }
    }

    let progressView = UIProgressView(progressViewStyle: .bar)

    private var displayLink: CADisplayLink?
    private var displayedProgress: Double = 0
    private var targetProgress: Double = 0
    /// Bumped by every `start()` / `hide()` so a stale fade-out completion cannot hide a fresh load.
    private var generation = 0

    deinit {
        displayLink?.invalidate()
    }

    /// Resets to zero and shows the bar for a new navigation.
    func start() {
        generation += 1
        stopDisplayLink()
        displayedProgress = 0
        targetProgress = 0
        progressView.layer.removeAllAnimations()
        progressView.setProgress(0, animated: false)
        progressView.alpha = 1
        progressView.isHidden = false
    }

    /// Moves the target forward; values below the current target are ignored.
    func update(_ progress: Double) {
        let clamped = min(max(progress, 0), 1)
        guard clamped > targetProgress else { return }
        targetProgress = clamped
        startDisplayLinkIfNeeded()
    }

    /// Fills the bar to the end and fades it out.
    func finish() {
        targetProgress = 1
        startDisplayLinkIfNeeded()
    }

    /// Hides the bar immediately, e.g. when the load fails.
    func hide() {
        generation += 1
        stopDisplayLink()
        progressView.layer.removeAllAnimations()
        progressView.isHidden = true
        progressView.alpha = 1
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil else { return }
        let proxy = DisplayLinkProxy()
        proxy.target = self
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.handle(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func step(_ link: CADisplayLink) {
        let elapsed = max(0, link.targetTimestamp - link.timestamp)
        let remaining = targetProgress - displayedProgress

        guard remaining > 0.001 else {
            displayedProgress = targetProgress
            progressView.setProgress(Float(displayedProgress), animated: false)
            if targetProgress >= 1 {
                fadeOut()
            } else {
                stopDisplayLink()
            }
            return
        }

        // Exponential ease, plus a minimum speed so the bar never stalls near its target.
        let eased = remaining * (1 - exp(-elapsed * 5))
        let minimumStep = elapsed * 0.12
        displayedProgress = min(displayedProgress + max(eased, minimumStep), targetProgress)
        progressView.setProgress(Float(displayedProgress), animated: false)
    }

    private func fadeOut() {
        stopDisplayLink()
        let fadeGeneration = generation
        UIView.animate(
            withDuration: 0.25,
            delay: 0.1,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.progressView.alpha = 0
        } completion: { _ in
            guard self.generation == fadeGeneration else { return }
            self.progressView.isHidden = true
            self.progressView.alpha = 1
        }
    }
}
#endif
