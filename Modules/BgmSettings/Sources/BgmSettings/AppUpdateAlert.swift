// BgmSettings
// Shared alert builders for app-update results.

#if canImport(UIKit)
import BgmLogger
import UIKit

enum AppUpdateAlert {
    private static let logger = BgmLogger.module("BgmSettings")

    /// Alert shown when a newer build is published.
    ///
    /// "立即更新" opens `manifest.downloadURL` in the system browser; an open failure shows a
    /// follow-up alert on `presenter`.
    static func updateAvailable(
        _ manifest: AppUpdateManifest,
        presenter: UIViewController
    ) -> UIAlertController {
        let alert = UIAlertController(
            title: "发现新版本 \(manifest.version)",
            message: message(for: manifest),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "稍后", style: .cancel))
        alert.addAction(UIAlertAction(title: "立即更新", style: .default) { _ in
            logger.i("Opening update download URL: \(manifest.downloadURL.absoluteString)")
            UIApplication.shared.open(manifest.downloadURL, options: [:]) { [weak presenter] success in
                guard !success, let presenter,
                      presenter.viewIfLoaded?.window != nil,
                      presenter.presentedViewController == nil else { return }
                presenter.present(
                    simple(title: "无法打开下载链接", message: "请稍后重试。"),
                    animated: true
                )
            }
        })
        return alert
    }

    /// Single-button informational alert.
    static func simple(title: String, message: String) -> UIAlertController {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        return alert
    }

    static func message(for manifest: AppUpdateManifest) -> String {
        var lines: [String] = []
        if let notes = manifest.releaseNotes, !notes.isEmpty {
            lines.append(notes)
        }
        if let build = manifest.build {
            lines.append("新版本构建号：\(build)")
        }
        if lines.isEmpty {
            lines.append("服务器上发布了新版本，是否前往下载？")
        }
        return lines.joined(separator: "\n\n")
    }
}
#endif
