// BgmSourceModule
// Offline video playback view controller backed by FSPlayer via SourceNativePlayerView.

#if canImport(UIKit)
import Foundation
import UIKit

/// Plays a locally downloaded video file using the shared FSPlayer native surface.
public final class SourceOfflinePlayerViewController: UIViewController, UITableViewDataSource {
    private struct MetadataRow {
        let title: String
        let value: String
    }

    private static let bottomCanvasColor = UIColor(red: 0.086, green: 0.086, blue: 0.095, alpha: 1.0)
    private static let listSeparatorColor = UIColor.white.withAlphaComponent(0.10)

    private let fileURL: URL
    private let seriesTitle: String
    private let episodeTitle: String
    private let sourceInfo: String?
    private let fileSizeBytes: Int64?

    private let topBarView = PlaybackNavigationBarView()
    private let playerView = SourceNativePlayerView()
    private let bottomContainerView = UIView()
    private let ambientLightView = PlaybackAmbientLightView()
    private let ambientProcessor = PlaybackAmbientProcessor()
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let metadataRows: [MetadataRow]

    public init(
        fileURL: URL,
        seriesTitle: String,
        episodeTitle: String,
        sourceInfo: String? = nil,
        fileSizeBytes: Int64? = nil
    ) {
        self.fileURL = fileURL
        self.seriesTitle = seriesTitle
        self.episodeTitle = episodeTitle
        self.sourceInfo = sourceInfo
        self.fileSizeBytes = fileSizeBytes

        var rows: [MetadataRow] = []
        if !seriesTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rows.append(MetadataRow(title: "番剧名称", value: seriesTitle))
        }
        if !episodeTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rows.append(MetadataRow(title: "集数", value: episodeTitle))
        }
        if let sourceInfo, !sourceInfo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rows.append(MetadataRow(title: "来源与线路", value: sourceInfo))
        }
        if let fileSizeBytes, fileSizeBytes > 0 {
            let formatted = ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
            rows.append(MetadataRow(title: "文件大小", value: formatted))
        }
        self.metadataRows = rows

        super.init(nibName: nil, bundle: nil)
        let trimmedEpisode = episodeTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSeries = seriesTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSeries.isEmpty && !trimmedEpisode.isEmpty {
            title = "\(trimmedSeries) · \(trimmedEpisode)"
        } else {
            title = trimmedEpisode.isEmpty ? trimmedSeries : trimmedEpisode
        }
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var title: String? {
        didSet {
            topBarView.title = title
        }
    }

    public override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    public override var shouldAutorotate: Bool { false }
    public override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Self.bottomCanvasColor
        navigationItem.largeTitleDisplayMode = .never
        topBarView.title = title
        updateTopBarLeftItem()
        configureViews()
        playerView.onAmbientFrame = { [weak self] frame in
            guard let self else { return }
            guard let frame else {
                self.ambientProcessor.reset()
                self.topBarView.updateAmbientImage(nil)
                self.ambientLightView.updateAmbientImage(nil)
                return
            }
            self.ambientProcessor.process(frame: frame) { [weak self] sample in
                guard let self else { return }
                self.topBarView.updateAmbientImage(sample.topBarImage)
                self.ambientLightView.updateAmbientImage(sample.bottomGlowImage)
            }
        }
        playerView.onFailure = { [weak self] message, errorCode in
            guard let self else { return }
            let code = (errorCode?.isEmpty == false ? errorCode : nil) ?? "LOCAL_PLAY_ERROR"
            self.playerView.showStatus("离线播放失败 (\(code))", loading: false, canRetry: true)
            BgmSourceModule.logger.e("Offline playback failed [\(code)]: \(message)")
        }
        playerView.onRetry = { [weak self] in
            self?.startPlayback()
        }
        startPlayback()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
        updateTopBarLeftItem()
        updateTopBarSafeAreaInset()
        setNeedsStatusBarAppearanceUpdate()
        navigationController?.setNeedsStatusBarAppearanceUpdate()
        navigationController?.tabBarController?.setNeedsStatusBarAppearanceUpdate()
        playerView.setVisible(true)
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        playerView.setVisible(false)
        if let navigationController,
           let top = navigationController.topViewController,
           top !== self,
           !(top is SourcePlaybackViewController),
           !(top is SourceOfflinePlayerViewController) {
            navigationController.setNavigationBarHidden(false, animated: animated)
        }
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || navigationController?.isBeingDismissed == true
            || navigationController?.viewControllers.contains(where: { $0 === self }) != true {
            resetAmbientEffects()
            playerView.stop()
        }
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        guard isViewLoaded else { return }
        updateTopBarSafeAreaInset()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateTopBarSafeAreaInset()
    }

    private func updateTopBarLeftItem() {
        let isRoot = navigationController == nil || navigationController?.viewControllers.first === self
        if isRoot {
            topBarView.leftBarButtonItem = UIBarButtonItem(
                barButtonSystemItem: .close,
                target: self,
                action: #selector(handleClose)
            )
        } else {
            topBarView.leftBarButtonItem = PlaybackNavigationBarView.makeBackBarButtonItem(
                target: self,
                action: #selector(handleBackTapped)
            )
        }
    }

    private func updateTopBarSafeAreaInset() {
        let topInset: CGFloat
        if let window = view.window, navigationController?.isNavigationBarHidden == false {
            topInset = window.safeAreaInsets.top
        } else {
            topInset = view.safeAreaInsets.top
        }
        topBarView.updateTopSafeAreaInset(topInset)
    }

    @objc private func handleBackTapped() {
        navigationController?.popViewController(animated: true)
    }

    private func configureViews() {
        bottomContainerView.overrideUserInterfaceStyle = .dark
        bottomContainerView.backgroundColor = Self.bottomCanvasColor

        tableView.backgroundColor = .clear
        tableView.separatorColor = Self.listSeparatorColor
        tableView.indicatorStyle = .white
        tableView.dataSource = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 48
        tableView.allowsSelection = false
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "OfflineMetaRow")

        for subview in [topBarView, playerView, bottomContainerView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        for subview in [ambientLightView, tableView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            bottomContainerView.addSubview(subview)
        }

        let aspect = playerView.heightAnchor.constraint(equalTo: playerView.widthAnchor, multiplier: 9.0 / 16.0)
        aspect.priority = .defaultHigh
        NSLayoutConstraint.activate([
            topBarView.topAnchor.constraint(equalTo: view.topAnchor),
            topBarView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topBarView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            playerView.topAnchor.constraint(equalTo: topBarView.bottomAnchor),
            playerView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            playerView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            playerView.heightAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.heightAnchor, multiplier: 0.45),
            aspect,
            bottomContainerView.topAnchor.constraint(equalTo: playerView.bottomAnchor),
            bottomContainerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomContainerView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ambientLightView.topAnchor.constraint(equalTo: bottomContainerView.topAnchor),
            ambientLightView.leadingAnchor.constraint(equalTo: bottomContainerView.leadingAnchor),
            ambientLightView.trailingAnchor.constraint(equalTo: bottomContainerView.trailingAnchor),
            ambientLightView.heightAnchor.constraint(equalToConstant: 180),
            tableView.topAnchor.constraint(equalTo: bottomContainerView.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: bottomContainerView.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: bottomContainerView.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: bottomContainerView.bottomAnchor),
        ])
        updateTopBarSafeAreaInset()
    }

    private func resetAmbientEffects() {
        ambientProcessor.reset()
        topBarView.updateAmbientImage(nil)
        ambientLightView.updateAmbientImage(nil)
    }

    private func startPlayback() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            playerView.showStatus("本地视频文件不存在", loading: false, canRetry: false)
            return
        }
        playerView.showStatus(nil, loading: false, canRetry: false)
        let playerTitle = title ?? episodeTitle
        playerView.play(url: fileURL, headers: [:], cookies: [], title: playerTitle)
    }

    @objc private func handleClose() {
        resetAmbientEffects()
        playerView.stop()
        dismiss(animated: true)
    }

    // MARK: - UITableViewDataSource

    public func numberOfSections(in tableView: UITableView) -> Int {
        metadataRows.isEmpty ? 0 : 1
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        metadataRows.count
    }

    public func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        "视频信息"
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "OfflineMetaRow", for: indexPath)
        let row = metadataRows[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = row.title
        content.secondaryText = row.value
        content.textProperties.font = .preferredFont(forTextStyle: .subheadline)
        content.textProperties.color = .secondaryLabel
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .body)
        content.secondaryTextProperties.color = .label
        content.secondaryTextProperties.numberOfLines = 0
        cell.contentConfiguration = content
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = UIColor(red: 0.16, green: 0.16, blue: 0.18, alpha: 0.68)
        background.visualEffect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        background.strokeColor = UIColor.white.withAlphaComponent(0.08)
        background.strokeWidth = 0.5
        cell.backgroundConfiguration = background
        return cell
    }
}
#endif
