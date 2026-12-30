// BgmDownload
// Table view cell displaying downloading, queued, completed, and failed download tasks.

#if canImport(UIKit)
import UIKit

final class DownloadTaskCell: UITableViewCell {
    static let reuseIdentifier = "DownloadTaskCell"

    struct Callbacks {
        let onCancel: (() -> Void)?
        let onRetry: (() -> Void)?
        let onDelete: (() -> Void)?
        let onSaveToPhotos: (() -> Void)?
        let onSaveToFiles: (() -> Void)?
        let onShare: (() -> Void)?
    }

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter
    }()

    private var callbacks: Callbacks?
    private(set) var taskID: UUID?

    private let iconView: UIImageView = {
        let view = UIImageView()
        view.contentMode = .scaleAspectFit
        view.setContentHuggingPriority(.required, for: .horizontal)
        view.setContentCompressionResistancePriority(.required, for: .horizontal)
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.numberOfLines = 2
        return label
    }()

    private let subtitleLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.numberOfLines = 1
        return label
    }()

    private let progressView: UIProgressView = {
        let view = UIProgressView(progressViewStyle: .default)
        view.trackTintColor = .tertiarySystemFill
        view.progressTintColor = .systemBlue
        view.isHidden = true
        return view
    }()

    private let statusLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        return label
    }()

    private let percentLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        label.textColor = .systemBlue
        label.textAlignment = .right
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }()

    private lazy var statusRowStack: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [statusLabel, percentLabel])
        stack.axis = .horizontal
        stack.alignment = .firstBaseline
        stack.spacing = 8
        return stack
    }()

    private lazy var textStack: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel, progressView, statusRowStack])
        stack.axis = .vertical
        stack.spacing = 4
        stack.setCustomSpacing(6, after: subtitleLabel)
        stack.setCustomSpacing(4, after: progressView)
        return stack
    }()

    private let cancelButton = DownloadTaskCell.makeIconButton(
        symbol: "xmark.circle.fill",
        tintColor: .tertiaryLabel,
        accessibilityLabel: "取消下载"
    )
    private let retryButton = DownloadTaskCell.makeIconButton(
        symbol: "arrow.clockwise.circle",
        tintColor: .systemBlue,
        accessibilityLabel: "重试下载"
    )
    private let deleteButton = DownloadTaskCell.makeIconButton(
        symbol: "trash.circle",
        tintColor: .systemRed,
        accessibilityLabel: "删除任务"
    )
    private let moreButton: UIButton = {
        let button = DownloadTaskCell.makeIconButton(
            symbol: "ellipsis.circle",
            tintColor: .secondaryLabel,
            accessibilityLabel: "更多操作"
        )
        button.showsMenuAsPrimaryAction = true
        return button
    }()

    private lazy var actionsStack: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [cancelButton, retryButton, deleteButton, moreButton])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 0
        stack.setContentHuggingPriority(.required, for: .horizontal)
        stack.setContentCompressionResistancePriority(.required, for: .horizontal)
        return stack
    }()

    private lazy var rootStack: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [iconView, textStack, actionsStack])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        contentView.addSubview(rootStack)
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 28),
            iconView.heightAnchor.constraint(equalToConstant: 28),

            rootStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            rootStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            rootStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            rootStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
        ])

        cancelButton.addTarget(self, action: #selector(handleCancelTapped), for: .touchUpInside)
        retryButton.addTarget(self, action: #selector(handleRetryTapped), for: .touchUpInside)
        deleteButton.addTarget(self, action: #selector(handleDeleteTapped), for: .touchUpInside)
    }

    func configure(with task: DownloadTaskRecord, callbacks: Callbacks) {
        taskID = task.id
        self.callbacks = callbacks
        titleLabel.text = task.displayTitle
        subtitleLabel.text = task.sourceSubtitle
        subtitleLabel.isHidden = task.sourceSubtitle.isEmpty

        cancelButton.isHidden = true
        retryButton.isHidden = true
        deleteButton.isHidden = true
        moreButton.isHidden = true
        progressView.isHidden = true
        percentLabel.isHidden = true
        statusLabel.textColor = .secondaryLabel
        selectionStyle = .none

        applyState(task.state)
    }

    func updateProgress(state: DownloadTaskState) {
        guard case .downloading = state else { return }
        applyState(state)
    }

    /// Returns the anchor view used for iPad popover presentation of action sheets and share sheets.
    var actionAnchorView: UIView {
        if !moreButton.isHidden { return moreButton }
        if !deleteButton.isHidden { return deleteButton }
        return contentView
    }

    private func applyState(_ state: DownloadTaskState) {
        let iconConfig = UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)
        switch state {
        case .downloading(let phase, let progress, let downloadedBytes, let totalBytes):
            iconView.image = UIImage(systemName: "arrow.down.circle.fill", withConfiguration: iconConfig)
            iconView.tintColor = .systemBlue
            progressView.isHidden = false
            cancelButton.isHidden = false

            switch phase {
            case .resolving:
                progressView.setProgress(0, animated: false)
                statusLabel.text = phase.displayTitle
                percentLabel.isHidden = true
            case .downloading:
                let clamped = Float(min(1.0, max(0.0, progress)))
                progressView.setProgress(clamped, animated: false)
                let downloadedText = Self.formatBytes(downloadedBytes)
                if let totalBytes, totalBytes > 0 {
                    statusLabel.text = "已下载 \(downloadedText) / \(Self.formatBytes(totalBytes))"
                } else {
                    statusLabel.text = downloadedBytes > 0 ? "已下载 \(downloadedText)" : "正在连接…"
                }
                percentLabel.text = "\(Int((clamped * 100).rounded()))%"
                percentLabel.isHidden = false
            case .remuxing:
                let clamped = Float(min(1.0, max(0.0, progress)))
                progressView.setProgress(clamped, animated: false)
                statusLabel.text = phase.displayTitle
                percentLabel.text = "\(Int((clamped * 100).rounded()))%"
                percentLabel.isHidden = false
            }

        case .queued:
            iconView.image = UIImage(systemName: "clock.fill", withConfiguration: iconConfig)
            iconView.tintColor = .systemOrange
            statusLabel.text = "即将开始下载"
            statusLabel.textColor = .systemOrange
            cancelButton.isHidden = false

        case .completed(_, let fileSize, _):
            iconView.image = UIImage(systemName: "play.rectangle.fill", withConfiguration: iconConfig)
            iconView.tintColor = .systemBlue
            statusLabel.text = "已完成 · \(Self.formatBytes(fileSize))"
            statusLabel.textColor = .secondaryLabel
            selectionStyle = .default
            moreButton.isHidden = false
            moreButton.menu = makeCompletedMenu()

        case .failed(let reason, _):
            iconView.image = UIImage(systemName: "exclamationmark.circle.fill", withConfiguration: iconConfig)
            iconView.tintColor = .systemRed
            statusLabel.text = "下载失败：\(reason)"
            statusLabel.textColor = .systemRed
            selectionStyle = .default
            retryButton.isHidden = false
            deleteButton.isHidden = false
        }
    }

    private func makeCompletedMenu() -> UIMenu {
        let savePhotos = UIAction(title: "保存到相册", image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in
            self?.callbacks?.onSaveToPhotos?()
        }
        let saveFiles = UIAction(title: "保存到系统文件", image: UIImage(systemName: "folder")) { [weak self] _ in
            self?.callbacks?.onSaveToFiles?()
        }
        let share = UIAction(title: "分享", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
            self?.callbacks?.onShare?()
        }
        let delete = UIAction(
            title: "删除",
            image: UIImage(systemName: "trash"),
            attributes: .destructive
        ) { [weak self] _ in
            self?.callbacks?.onDelete?()
        }
        return UIMenu(children: [savePhotos, saveFiles, share, delete])
    }

    private static func makeIconButton(
        symbol: String,
        tintColor: UIColor,
        accessibilityLabel: String
    ) -> UIButton {
        let button = UIButton(type: .system)
        button.tintColor = tintColor
        let config = UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        button.setImage(UIImage(systemName: symbol, withConfiguration: config), for: .normal)
        button.accessibilityLabel = accessibilityLabel
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 44),
            button.heightAnchor.constraint(equalToConstant: 44),
        ])
        return button
    }

    static func formatBytes(_ bytes: Int64) -> String {
        byteFormatter.string(fromByteCount: max(0, bytes))
    }

    @objc private func handleCancelTapped() {
        callbacks?.onCancel?()
    }

    @objc private func handleRetryTapped() {
        callbacks?.onRetry?()
    }

    @objc private func handleDeleteTapped() {
        callbacks?.onDelete?()
    }
}
#endif
