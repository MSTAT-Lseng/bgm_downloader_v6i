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
        overlay.present(in: presenter.view)
        busyOverlay = overlay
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

/// Full-screen blocking spinner shown while an archive is being built or imported.
private final class ImportExportBusyOverlay: UIView {
    private let messageLabel = UILabel()

    init(message: String) {
        super.init(frame: .zero)
        backgroundColor = UIColor.systemBackground.withAlphaComponent(0.72)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        let indicator = UIActivityIndicatorView(style: .large)
        indicator.translatesAutoresizingMaskIntoConstraints = false
        indicator.startAnimating()

        messageLabel.text = message
        messageLabel.font = .preferredFont(forTextStyle: .subheadline)
        messageLabel.adjustsFontForContentSizeCategory = true
        messageLabel.textColor = .secondaryLabel
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 0
        messageLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = UIStackView(arrangedSubviews: [indicator, messageLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
        ])

        isAccessibilityElement = true
        accessibilityLabel = message
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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
    }

    func dismiss() {
        removeFromSuperview()
    }
}
#endif
