# BgmDownload

## Status

Implemented and wired into `MainTabBarController` (entry buttons on the Favorites tab and native playback screen).

## Responsibility

Manages local video caching and downloaded media:
- The batch selection sheet opens on the active line and preselects the playing episode if it belongs to that line and has not been downloaded. Completed episodes remain visible and cannot be selected, including through Select All.
- Persistent download queue (`Application Support/BgmDownloader/Downloads/`) respecting `BgmCore.PlaybackPreferences.maxConcurrentDownloads` (`1`, `3`, or `5`; default `3`).
- Ephemeral HTTP downloader supporting direct video files and HLS (`m3u8`) playlists (master variant selection by highest `BANDWIDTH`, AES-128 CBC decryption, `#EXT-X-MAP` fMP4 passthrough, and lossless MPEG-TS-to-MP4 remuxing with fake-header stripping and `.ts` fallback).
- Three-section download management UI (`正在下载`, `待下载`, `已下载` including failed items) with top pill filter bar, smooth throttled progress updates, retry/cancel, and completed-video actions (save to Photos, save to Files, share, delete, and host-injected offline playback).

Saving to Photos checks local file contents and album compatibility after add-only authorization. Compatible videos go straight to Photos. For MPEG-TS and M2TS, the saver first tries a lossless MP4 remux in bounded reads. If remuxing fails or the video is incompatible, it attempts an MP4 transcode with AVFoundation. The UI shows progress by stage. Temporary copies are removed after Photos finishes or preparation fails. The original download remains available for playback, Files, and sharing.

## Structure

- `Modules/BgmDownload/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmDownload/Sources/BgmDownload/`
  - `BgmDownload.swift` — module version and logger.
  - `DownloadError.swift` — localized Chinese error descriptions.
  - `DownloadModels.swift` — catalog, resolution, filter, and persisted task models.
  - `HLSPlaylistParser.swift` — RFC 8216 master/media playlist parser (`#EXT-X-KEY`, `#EXT-X-MAP`, `#EXT-X-BYTERANGE`, `#EXT-X-DISCONTINUITY`, `#EXT-X-ENDLIST` check).
  - `HLSTSMuxer.swift` — fMP4 passthrough and MPEG-TS demux/AVAssetWriter MP4 remuxer with fake-header stripping and stripped `.ts` fallback.
  - `VideoStreamDownloader.swift` — ephemeral `URLSession` chunk-streaming direct and HLS downloader with `URLRewriteCenter` support and AES-128 decryption.
  - `DownloadManager.swift` — `@MainActor` queue scheduler, persistence, startup recovery, deduplication, and `PlaybackPreferences` observer.
  - `DownloadSelectionSheetViewController.swift` — bottom-sheet line menu and multi-select episode list.
  - `DownloadStatusFilterBarView.swift` — top pill filter bar with live counts.
  - `DownloadTaskCell.swift` — cell rendering active progress, queued, completed menu, and failed retry/delete states.
  - `PhotoVideoSaver.swift` — media compatibility checks, temporary MP4 conversion, and PhotoKit import.
  - `DownloadListViewController.swift` — download management page with Photos/Files/Share/Delete actions.
- `Modules/BgmDownload/Tests/BgmDownloadTests/` — unit tests for playlist parsing, transport stream detection and remux failure, and queue failure/deduplication logic.

## Dependencies

- `BgmCore`
- `BgmLogger`
- Apple system frameworks: `Foundation`, `UIKit`, `Photos`, `AVFoundation`, `CoreMedia`, `AudioToolbox`, `CommonCrypto`, `UniformTypeIdentifiers`

## Public API

- `DownloadManager(rootDirectoryURL:playbackPreferences:notificationCenter:streamResolver:)` — `@MainActor`; `tasks`, `setStreamResolver(_:)`, `existingStatus(sourcePackageName:playPageURL:)`, `enqueueBatch(...)`, `cancelTask(id:)`, `retryTask(id:)`, `removeTask(id:)`, `localFileURL(for:)`.
- `DownloadSelectionSheetViewController(seriesTitle:lines:initialLineIndex:initialSelectedEpisode:existingStatusProvider:onConfirmDownload:)`.
- `DownloadListViewController(manager:onPlayVideo:)`.
- Models: `DownloadCatalogEpisode`, `DownloadCatalogLine`, `DownloadExistingEpisodeStatus`, `DownloadResolvedStream`, `DownloadStreamResolution`, `DownloadStreamResolver`, `DownloadActivePhase`, `DownloadTaskState`, `DownloadStatusCategory`, `DownloadFilter`, `DownloadTaskRecord`, `DownloadError`.

## Validation Policy

Only syntax and type-level checks (`swiftc -parse`, `swiftc -typecheck`) are run by default. Building and running tests require explicit user approval.
