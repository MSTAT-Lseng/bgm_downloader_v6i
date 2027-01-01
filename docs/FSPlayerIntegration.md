# FSPlayer Integration

`BgmSourceModule` uses the official `FSPlayer` binary product from
`https://github.com/debugly/fsplayer-spm.git`, pinned to `1.1.5`.
The release was published on December 18, 2026. Its Objective-C framework uses
FFmpeg for playback, not AVPlayer. The framework is dynamic; FFmpeg is linked
statically inside it. The official XCFramework includes iOS arm64 and iOS
Simulator arm64/x86_64 slices and requires iOS 12 or later.

## Bridge Contract

- `SourcePlayerBridge` owns the FSPlayer instance and native UIKit controls.
  Call its public API on the main thread. Swift continues to use
  `SourceNativePlayerView` without importing upstream Objective-C APIs.
- Creation uses `initWithContent:options:` with a string URL or local file path.
  All bridge playback times and durations are **seconds**. The release's
  `FSMediaPlayback.h` duration comment incorrectly says milliseconds; the actual
  getter divides the engine's milliseconds by 1000.
- Header names must be HTTP tokens; values containing control characters are
  rejected. Duplicate case-insensitive names are rejected. `User-Agent` maps to
  the format option `user_agent`; `Referer` maps to `referer`. Other fields use
  one CRLF-terminated `headers` block. An explicit `Cookie` header takes
  precedence over supplied cookies. Otherwise cookies are filtered by the
  app's existing normalized domain/subdomain rules, path boundary, secure flag,
  and expiry before forming the request header.
- A common-run-loop timer updates progress every 250 ms. Duration must be
  positive and finite before seeking is enabled. Player notifications and
  delayed callbacks are checked against both player identity and generation.
- The scrubber is a custom-drawn `UIControl` with a 44-point touch region,
  pan/tap preview/commit/cancellation, and VoiceOver adjustment. Navigation's
  edge-pop and iOS 26+ content-pop recognizers wait for its pan to fail, so drags
  starting on the scrubber seek instead of navigating back. Inline and fullscreen
  use the same single row: playback button, flexible-width scrubber, intrinsic-width
  timestamps, and fullscreen button, with no extra gap after the playback button
  or before the fullscreen button. A system speed menu sits between the timestamps
  and fullscreen button only when the window's interface orientation is landscape;
  it collapses without reserving space in portrait. It offers 0.5, 0.75, 1, 1.25,
  1.5, and 2 times playback via FSPlayer's `playbackRate`. The selected rate stays
  with the host across episode changes and fullscreen transitions (initially 1).
  Holding the video for 0.5 seconds temporarily plays at the configured
  `longPressPlaybackRate` (default 2 times) in either orientation,
  hides the title and control bars, and shows a compact top badge ("正在 X 倍速快进");
  release, cancellation, pause, interruption, disappearance, playback completion,
  replacement, and fullscreen transitions restore the selected rate. Double-tapping
  the left or right half of the video seeks backward or forward by the configured
  `doubleTapSeekInterval` (default 10 seconds).
  The tapped half briefly shows a direction icon above the configured seconds label
  (e.g. `10s`). Single taps wait for
  double taps to fail before toggling the controls. Control, title-bar, and seek-bar
  touches do not trigger double-tap, hold, or pan gestures. Controls stay visible
  while using the speed menu. Single-finger pan gestures on the video surface lock by
  initial axis: vertical drags on the left half adjust screen brightness (`windowScene.screen.brightness`),
  vertical drags on the right half adjust system volume (via `AVAudioSession.outputVolume`
  and an offscreen `MPVolumeView` slider shown only during the drag), and horizontal
  drags scrub playback progress (while preserving inline portrait leading-edge back
  swipes). All three pan modes show a centered translucent HUD. Buttons retain 44-point
  hit regions. The scrubber redraws when its bounds change.
  The control bar background extends to the host edges, with controls inside the
  safe area. Source loading,
  selection prompt, resolution, failure, retry, and optional browser-fallback
  feedback belongs to an overlay inside the host (supporting an optional
  illustration above the status text and passing structured error codes on
  playback failure), so it follows fullscreen reparenting without resizing the
  episode list.
  The title bar background reaches the host edges; its text respects safe areas and
  it is hidden in portrait, appearing only in landscape/fullscreen (using `Subheadline`
  or `Footnote` if an inline layout is used on compact height).
- The bridge disables FSPlayer's automatic AVAudioSession management and owns
  interruption, route-loss, visibility, and foreground policy. FSPlayer's
  `autoResumeOnForeground:` is explicitly disabled to avoid competing resume
  intent (its public `pause` clears its internal lifecycle resume flag).
  Resume requires retained user play intent, a visible player, either an active
  app or active/starting Picture in Picture, and no active
  interruption. Interruption completion also requires the system's
  `AVAudioSessionInterruptionOptionShouldResume`. A pending interruption resume
  ignores delayed engine pause notifications until playback starts, so they do
  not masquerade as PiP user commands. Manual pause is not undone by
  returning from a browser or foreground transition.
- Picture in Picture is enabled before creating FSPlayer and prepared after the
  first rendered video frame while playback is requested. AVKit's automatic inline
  transition gets a bounded grace period when the app becomes inactive, without
  explicitly opening PiP for Control Center or alerts. Paused inline players destroy the
  prepared controller so they cannot start automatic PiP. System PiP play/pause
  updates the host's intent. Failed, closed, or timed-out starts suspend playback
  in background without reporting a fatal stream error. Foreground entry cancels
  pending starts, stops PiP, and restores inline/fullscreen playback. Replacement
  and stop destroy the controller. The app declares the `audio` background mode.
- When playback spends time in background without active PiP, foreground recovery
  also covers manually paused videos. Hardware decoders (the pinned framework's
  `monitor.vdecoder` prefix `avcodec-hw `) use public `switchVideoDecoder:YES` to
  reopen the video component and seek to its cached position while preserving
  pause state. Software decoding refreshes the current frame without reopening.
  This does not recreate the player or discard request headers, cookies, or speed.
  Decoder reopening/seek acceptance is not first-frame completion evidence.
- With autoplay disabled, the `Prepared` schedule explicitly enters audio-session
  activation and `play`, even though FSPlayer's `isPlaying` also returns true for
  that schedule. Subsequent reconciliation retains the existing running-player
  guard and pause/resume policy.
- Fullscreen is a public `UIViewController` presentation that reparents the
  same host/rendering surface and restores its original constraints on exit.
  A custom UIKit animator maps the inline view's corners into the transition
  container and uses a black clipping wrapper with uniform video scaling (based
  on `naturalSize`, defaulting to 16:9) and pre-sized target host bounds. On exit,
  the host is restored into its inline container synchronously before completing
  the transition, preventing aspect-ratio squash and post-rotation Metal drawable
  resize flashes. Reduce Motion uses a short crossfade instead.
  The AppDelegate orientation hook returns landscape only while this window
  contains that fullscreen controller and it is not being dismissed, allowing
  the returning page to rotate during dismissal. No UIDevice orientation
  mutation, swizzling, or private rotation APIs are used.
- Replacing or stopping playback removes per-player observers, invalidates
  timers and callback generations, removes the rendering view, and calls
  `shutdown`. Stop also exits fullscreen, including a pending presentation.
- Optional ambient sampling (`ambientSamplingEnabled` and `ambientFrameHandler`)
  captures throttled snapshots (~4 Hz) through `FSVideoRenderingProtocol`'s
  ARC-managed `snapshot` method only during visible, foreground, inline playback
  (plus immediate refreshes on first rendered frame, post-seek settle, and
  fullscreen dismissal), and clears them on finish, fatal error, or player stop.

## Playback Timing Diagnostics

The bridge installs FSPlayer's process-wide `setLogHandler` once, before creating
the first player. Engine log fragments are forwarded immediately on their emitting
threads to unified logging (subsystem `m20.bgm.downloader.v5`, category
`NativePlayer`), retaining the current FSPlayer log level. Each entry includes an
explicit ISO 8601 timestamp, monotonic seconds (`mono`), thread ID, and main-thread
flag. Fragments are not accumulated until a newline, so partial `Duration` output
keeps its original timing. These diagnostics are console logs, not entries in the
Settings log export.

Bridge events include a per-request `trace` UUID and monotonic `elapsed`
milliseconds from `playURL` entry, including previous-player cleanup. Start/return
markers measure player creation, preparation dispatch, playback-rate assignment,
audio category/activation/deactivation calls, playback dispatch, and shutdown
dispatch. Audio session results include success and error domain/code. Reconcile
logs record lifecycle gates, playback schedule, and the resulting start decision.
Preparation, `play`, and shutdown returns do not imply asynchronous completion.

Inline notification observers record input opening, stream discovery, component
and decoder opening, prepared, first audio/video decode, first audio/video render,
and playback/load-state changes without dispatching logging to the main queue.
Prepared handling also has separate main-queue begin/end markers. These timestamps
measure notification delivery from FSPlayer's wrapper; delays before the wrapper
posts a notification must be interpreted alongside the engine logs. Raw engine
logs are process-wide and have no per-player trace ID; correlate them by `mono`.

## Distribution License

FSPlayer is **LGPL-2.1-or-later**, not MIT. The release includes statically linked
FFmpeg and other dependencies. Before distributing an app containing this
binary, review the exact release's license/notice files and dependency build
configuration. Preserve copyright and license notices, include the required
license texts, and meet corresponding-source and library-modification/relinking
requirements for the applicable licenses. A dynamic framework alone does not
establish compliance, especially when its dependencies are statically linked.

App Store distribution, code signing, and the ability to replace/relink a
modified library need a specific compliance review before release. This
integration note is not a legal determination or a substitute for that review.

The in-app "开源许可证" page (Settings) bundles the license texts of FSPlayer and of
the libraries it links statically, with the versions listed in
[BgmSettings.md](BgmSettings.md). Those texts are license notices only; the
corresponding-source and relinking requirements above still apply.

## Official Evidence

- [Release and binary assets](https://github.com/debugly/fsplayer/releases/tag/1.1.5)
- [Pinned package manifest](https://github.com/debugly/fsplayer-spm/blob/1.1.5/Package.swift)
- [Public playback API](https://github.com/debugly/fsplayer/blob/1.1.5/ijkmedia/wrapper/apple/FSMediaPlayback.h)
- [Actual timing/lifecycle implementation](https://github.com/debugly/fsplayer/blob/1.1.5/ijkmedia/wrapper/apple/FSPlayer.m)
- [Options API](https://github.com/debugly/fsplayer/blob/1.1.5/ijkmedia/wrapper/apple/FSOptions.h)
- [LGPL text](https://github.com/debugly/fsplayer/blob/1.1.5/COPYING.LGPLv2.1)
- [Third-party notices](https://github.com/debugly/fsplayer/blob/1.1.5/NOTICE)

Only syntax/file-format and package-resolution checks were used during the
migration. App builds, tests, simulator actions, and runtime playback/fullscreen
verification require separate user approval.
