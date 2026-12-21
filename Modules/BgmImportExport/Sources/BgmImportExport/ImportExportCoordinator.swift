// BgmImportExport
// UIKit coordinator driving export (share sheet) and import (document picker) from a host screen.

#if canImport(UIKit)
import UIKit
import UniformTypeIdentifiers

/// Hosts the import/export user flow on top of `ImportExportService`:
/// exporting produces a `.zip` handed to the system share sheet, importing opens the document
/// picker and reports the per-section result.
@MainActor
public final class ImportExportCoordinator: NSObject, UIDocumentPickerDelegate {
    private let service: ImportExportService
    private let onImportFinished: ((ImportExportResult) -> Void)?

    private weak var presenter: UIViewController?
    private var busyOverlay: ImportExportBusyOverlay?
    private var isBusy = false

    /// - Parameters:
    ///   - service: Store-backed import/export service.
    ///   - onImportFinished: Called on the main actor after a successful import run, before the
    ///     result alert is dismissed. Use it to refresh screens that display favorites or sources.
    public init(
        service: ImportExportService = ImportExportService(),
        onImportFinished: ((ImportExportResult) -> Void)? = nil
    ) {
        self.service = service
        self.onImportFinished = onImportFinished
        super.init()
    }

    /// Exports the archive and presents the system share sheet for it.
    public func exportArchive(from presenter: UIViewController) {
        guard !isBusy else { return }
        self.presenter = presenter
        beginBusy(in: presenter)

        let service = self.service
        Task { [weak self] in
            do {
                let archiveURL = try await service.exportArchive()
                guard let self else { return }
                self.endBusy()
                self.presentShareSheet(for: archiveURL, from: presenter)
            } catch {
                guard let self else { return }
                self.endBusy()
                BgmImportExport.logger.e("Export failed", error: error)
                self.presentAlert(title: "导出失败", message: error.localizedDescription, from: presenter)
            }
        }
    }

    /// Presents the document picker to import a full archive, a favorites file, or a source package.
    public func importArchive(from presenter: UIViewController) {
        guard !isBusy else { return }
        self.presenter = presenter
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.zip, .json, .archive],
            asCopy: true
        )
        picker.allowsMultipleSelection = false
        picker.delegate = self
        presenter.present(picker, animated: true)
    }

    // MARK: - Import handling

    private func handlePickedFile(_ fileURL: URL) {
        guard let presenter else { return }
        guard !isBusy else { return }
        beginBusy(in: presenter)

        let service = self.service
        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await service.importPayload(from: fileURL)
                self.endBusy()
                self.onImportFinished?(result)
                self.presentResult(result, from: presenter)
            } catch {
                self.endBusy()
                BgmImportExport.logger.e("Import failed (\(fileURL.lastPathComponent))", error: error)
                self.presentAlert(title: "导入失败", message: error.localizedDescription, from: presenter)
            }
        }
    }

    private func presentResult(_ result: ImportExportResult, from presenter: UIViewController) {
        let alert = UIAlertController(
            title: result.hasFailures ? "部分内容导入失败" : "导入完成",
            message: result.summaryMessage,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "好", style: .default))
        presenter.present(alert, animated: true)
    }

    private func presentShareSheet(for fileURL: URL, from presenter: UIViewController) {
        let activityController = UIActivityViewController(
            activityItems: [fileURL],
            applicationActivities: nil
        )
        if let popover = activityController.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX,
                y: presenter.view.bounds.midY,
                width: 0,
                height: 0
            )
            popover.permittedArrowDirections = []
        }
        presenter.present(activityController, animated: true)
    }

    private func presentAlert(title: String, message: String, from presenter: UIViewController) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        presenter.present(alert, animated: true)
    }

    // MARK: - Busy state

    private func beginBusy(in presenter: UIViewController) {
        isBusy = true
        let overlay = ImportExportBusyOverlay(message: "正在处理…")
        overlay.present(in: Self.overlayContainer(for: presenter))
        busyOverlay = overlay
    }

    /// Container the blocking overlay is attached to.
    ///
    /// The host may be a `UITableViewController`, whose `view` is the table view itself; adding
    /// the overlay there would make it scroll with the content instead of covering the screen.
    /// Attaching to the window keeps it centered on the screen.
    private static func overlayContainer(for presenter: UIViewController) -> UIView {
        presenter.viewIfLoaded?.window ?? presenter.view
    }

    private func endBusy() {
        isBusy = false
        busyOverlay?.dismiss()
        busyOverlay = nil
    }

    // MARK: - UIDocumentPickerDelegate

    public func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        guard let firstURL = urls.first else { return }
        handlePickedFile(firstURL)
    }
}

/// Full-screen blocking dim layer with a centered modal card, shown while an archive is
/// being built or imported.
private final class ImportExportBusyOverlay: UIView {
    private let messageLabel = UILabel()
    private let cardView = UIView()
    private let indicator = UIActivityIndicatorView(style: .large)

    /// Card surface: dark in dark mode, white in light mode.
    private static let cardBackgroundColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 0.12, alpha: 0.96)
            : UIColor.white
    }

    /// Full-screen dim layer: a 50% black scrim in dark mode, a lighter one in light mode.
    private static let dimBackgroundColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.black.withAlphaComponent(0.5)
            : UIColor.black.withAlphaComponent(0.25)
    }

    /// Message color: white in dark mode, black in light mode.
    private static let messageColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor.white : UIColor.black
    }

    /// Hairline around the card, tuned per appearance.
    private static func cardBorderColor(for traits: UITraitCollection) -> CGColor {
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.12).cgColor
            : UIColor.black.withAlphaComponent(0.08).cgColor
    }

    /// Drop shadow strength of the card: strong in dark mode, softer in light mode.
    private static func cardShadowOpacity(for traits: UITraitCollection) -> Float {
        traits.userInterfaceStyle == .dark ? 0.45 : 0.16
    }

    init(message: String) {
        super.init(frame: .zero)
        backgroundColor = Self.dimBackgroundColor
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        indicator.translatesAutoresizingMaskIntoConstraints = false
        indicator.color = Self.messageColor
        indicator.startAnimating()

        messageLabel.text = message
        messageLabel.font = .preferredFont(forTextStyle: .headline)
        messageLabel.adjustsFontForContentSizeCategory = true
        messageLabel.textColor = Self.messageColor
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 0
        messageLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = UIStackView(arrangedSubviews: [indicator, messageLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false

        // Layered card: a soft outer glow, an elevated surface, and a hairline highlight on top.
        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.backgroundColor = Self.cardBackgroundColor
        cardView.layer.cornerRadius = 22
        cardView.layer.cornerCurve = .continuous
        cardView.layer.shadowColor = UIColor.black.cgColor
        cardView.layer.shadowOpacity = Self.cardShadowOpacity(for: traitCollection)
        cardView.layer.shadowRadius = 28
        cardView.layer.shadowOffset = CGSize(width: 0, height: 14)
        cardView.layer.borderWidth = 1
        cardView.layer.borderColor = Self.cardBorderColor(for: traitCollection)
        cardView.addSubview(stack)
        addSubview(cardView)

        NSLayoutConstraint.activate([
            cardView.centerXAnchor.constraint(equalTo: centerXAnchor),
            cardView.centerYAnchor.constraint(equalTo: centerYAnchor),
            cardView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 40),
            cardView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -40),
            cardView.widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
            stack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 28),
            stack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -28),
            stack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -24),
        ])

        isAccessibilityElement = true
        accessibilityLabel = message
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) else { return }
        cardView.layer.borderColor = Self.cardBorderColor(for: traitCollection)
        cardView.layer.shadowOpacity = Self.cardShadowOpacity(for: traitCollection)
    }

    func present(in container: UIView) {
        container.addSubview(self)
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: container.topAnchor),
            leadingAnchor.constraint(equalTo: container.leadingAnchor),
            trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        isHidden = false
        cardView.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        cardView.alpha = 0
        UIView.animate(
            withDuration: 0.22,
            delay: 0,
            usingSpringWithDamping: 0.85,
            initialSpringVelocity: 0.4,
            options: [.allowUserInteraction]
        ) {
            self.cardView.transform = .identity
            self.cardView.alpha = 1
        }
    }

    func dismiss() {
        UIView.animate(
            withDuration: 0.18,
            animations: {
                self.cardView.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
                self.cardView.alpha = 0
                self.alpha = 0
            },
            completion: { _ in
                self.removeFromSuperview()
                self.alpha = 1
            }
        )
    }
}
#endif
