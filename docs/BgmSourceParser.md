# BgmSourceParser

## Status

Core parser engine, per-source persistent storage, signature/update verifier, and `WKWebView` cookie verification controller implemented. Package installation, remote YAML update checking, and source management UI are implemented in [BgmSourceModule.md](BgmSourceModule.md).

## Responsibility

Unpacks, validates, and executes `.zip`-packaged search source modules across three progressive capabilities (search, episode list extraction, and playable video URL resolution), plus extensible custom features.

For authoring `.zip` source modules, see:
- English Developer Guide: [SOURCE_MODULE_DEVELOPER_GUIDE.md](SOURCE_MODULE_DEVELOPER_GUIDE.md)
- Chinese Developer Guide: [SOURCE_MODULE_DEVELOPER_GUIDE.zh-CN.md](SOURCE_MODULE_DEVELOPER_GUIDE.zh-CN.md)

## Technical Selection

| Layer | Selection | Rationale |
| --- | --- | --- |
| Package container | `.zip` via system `zlib` (`SourceZipArchive`) | Zero external archive library; Stored/Deflate decompression with CRC-32 verification and zip-slip/bomb limits. |
| Module manifest | `manifest.yaml` / `manifest.yml` via pure-Swift YAML 1.2 parser (`SourceYAMLParser`) | Human-friendly declarative metadata with comments and block scalars, without C YAML dependencies. |
| Module scripting | ES6+ JavaScript on Apple `JavaScriptCore` (`SourceJSRuntime`) | Native iOS 15+ engine, synchronous deterministic sandboxing on a background worker queue, CommonJS `require()` support across packaged `.js` files. |
| HTML DOM parsing | `SwiftSoup` (`SwiftSoupHTMLBridgeFactory`) | Full CSS selector queries (`select`, `selectFirst`, `text`, `attr`, `absUrl`, DOM traversal) backed by a per-call handle table that prevents JS/ObjC retain cycles. |
| Persistent storage | Atomic JSON per `packageName` (`SourcePersistentStore`) | Shared across all features of the same module (`search`, `episodes`, `video`, extensions) while isolated across different packages. |
| Cookie verification | `WKWebView` (`SourceCookieVerificationViewController`) | Uses `WKWebsiteDataStore.nonPersistent()` and the module's custom `User-Agent`, saving extracted cookies into `SourcePersistentStore` when the user taps "完成验证". |
| Update verification | `CryptoKit` Ed25519 + token pinning (`SourceSignatureVerifier`) | Verifies package file SHA-256 digests against detached `SIGNATURE` (or inline signature) and pins publisher identity + monotonic `versionCode` across updates. |

## Structure

- `Modules/BgmSourceParser/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmSourceParser/Sources/BgmSourceParser/`
  - `BgmSourceParser.swift` — Parser version (`1.0.1`) and default `User-Agent`.
  - `SourceParserError.swift` — Localized error enum (Chinese UI descriptions), including headless WebView execution/timeout errors.
  - `SourceValue.swift` — `Codable`, `Sendable` dynamic value tree for YAML, storage, and JS bridging.
  - `SourceVersionRange.swift` — `SourceSemanticVersion` and SemVer range evaluator (`^`, `~`, `>=`, `<`, `-`, `x`, `||`).
  - `SourceYAMLParser.swift` — Pure-Swift YAML 1.2 subset parser.
  - `SourceZipArchive.swift` — `zlib`-backed ZIP reader with CRC-32 and path/size guards.
  - `SourceManifest.swift` — Manifest schema models, optional progressive fallback defaults, and `webView.scripts` validator.
  - `SourceWebViewScript.swift` — Multi-file WebView user script models (`SourceWebViewFallbackStage`, `SourceWebViewScriptInjectionTime`, `SourceWebViewUserScriptConfig`, `SourceWebViewUserScript`) with wildcard URL matching and isolated IIFE wrapping.
  - `SourceModels.swift` — `SourcePackage`, WebView fallback descriptors, and search/episode/video outcome models.
  - `SourceSignatureVerifier.swift` — Ed25519 cryptographic integrity & update identity verifier.
  - `SourcePersistentStore.swift` — Per-`packageName` key-value, cookie, and headless WebView authorization store (`SourceStorageRegistry`).
  - `SourceHeadlessWebView.swift` — Headless `WKWebView` contracts (`SourceHeadlessWebViewContract`), serialized first-time UIKit authorization coordinator, and offscreen `WKSourceHeadlessWebViewExecutor` with nested `<iframe>` support and isolated cookie seeding/sync-back.
  - `SourceHTTPClient.swift` — `SourceHTTPTransport`, ephemeral `URLSession` client, and charset decoder (`UTF-8`, `GBK`/`GB18030`, `Big5`, `Shift_JIS`, `EUC-JP`).
  - `SourceHTMLBridgeProtocol.swift` / `SourceHTMLBridge.swift` — `SwiftSoup` DOM handle bridge.
  - `SourceJSRuntime.swift` — `JavaScriptCore` sandbox (`html`, `http`, `storage`, `cookies`, `codec`, `url`, `require`, `bgm`, `console`), including `bgm.requestHeadlessWebView(...)`, `bgm.headless`, and `bgm.stage`.
  - `SourceParserSession.swift` — Main async session orchestrating `search`, `fetchEpisodes`, `resolveVideo`, and `executeExtension`.
  - `SourceCookieVerificationViewController.swift` — UIKit + WebKit interactive cookie verification controller.
- `Modules/BgmSourceParser/Tests/BgmSourceParserTests/` — YAML, SemVer, manifest validation, full pipeline, shared storage, and Ed25519 update tests.

## Dependencies

- `BgmCore`
- `BgmLogger` (persistent script diagnostics shared with the Settings log viewer)
- `SwiftSoup` (`2.7.0+`)
- Apple system frameworks: `Foundation`, `UIKit`, `WebKit`, `JavaScriptCore`, `CryptoKit`, `zlib`

## Public API Summary

- `SourcePackage.load(fromZipData:...)` / `SourcePackage.load(fromZipURL:...)` — Unpacks ZIP, parses `manifest.yaml`, checks `compatibleParserVersion`, loads icon, parser entry script, and standalone `webView.scripts` `.js` files, and verifies Ed25519 signature if present.
- `SourceSignatureVerifier.verifyUpdate(from:to:allowSameVersion:)` — Enforces identical `packageName`, monotonic `versionCode`, matching publisher key/token, and valid package signature.
- `SourceStorageRegistry` / `SourcePersistentStore` — Thread-safe key-value and cookie storage at `Application Support/BgmDownloader/SourceStorage/<packageName>.json`.
- `SourceParserSession`:
  - `supportsNativeSearch` / `supportsNativeEpisodes` / `supportsNativeVideo`
  - `webViewUserScripts(for:)` / `makeEpisodesWebViewAction(detailURL:)` / `makeVideoWebViewAction(playPageURL:)`
  - `search(keyword:) async throws -> SourceSearchOutcome` (`.openInBrowser`, `.requiresCookieVerification`, `.results([SourceSearchItem])`, `.failure(reason:message:)`)
  - `resolveSearchFailureMessage(reason:keyword:explicitMessage:challengeReason:error:defaultMessage:) async -> String?` — Optional module-customized search failure / empty / verification message resolution (`JS dynamic > formatSearchFailure hook > manifest features.search.messages > nil` for app defaults).
  - `fetchEpisodes(detailURL:) async throws -> SourceEpisodesOutcome` (`.openInBrowser`, `.requiresCookieVerification`, `.catalog(SourceEpisodeCatalog)`)
  - `resolveVideo(playPageURL:) async throws -> SourceVideoOutcome` (`.openInBrowser`, `.requiresCookieVerification`, `.stream(SourceVideoStream)`)
  - `executeExtension(featureName:input:) async throws -> SourceValue`
- `SourceCookieVerificationViewController(session:challenge:onCompletion:)` — Interactive captcha/cookie verification UI; saves cookies and completes when the user taps "完成验证".

## Implementation Notes

- Progressive fallback validation: `features.search` (with `request`) is required for all modules; `features.episodes` and `features.video` (as well as `supportsNativeSearch`, `supportsNativeEpisodes`, and `supportsNativeVideo`) are optional and default to `false`, falling back to the in-app WebView when omitted or disabled.
- Modules may declare one or more standalone `.js` files under `webView.scripts` (separate from the parser entry `script.js`) with `injectionTime` (`documentStart` / `documentEnd`), `forMainFrameOnly`, optional `stages` (`search`, `episodes`, `video`), and URL `match` / `exclude` wildcards for ad-blocking and page beautification in the in-app WebView. All packaged `.js` files are covered by Ed25519 package signature verification.
- Headless WebView (v1.0.1): Native `search`, `episodes`, and `video` scripts may call `bgm.requestHeadlessWebView(...)` with the triggering stage, script content (inline `script` or archive `scriptPath`), and explicit callback contract (`bgm.headless.contractFor(stage)`). On first invocation per `packageName`, the parser prompts the user once (allow = persisted allow; deny = persisted permanent denial; clearing persistent data or uninstalling resets the decision; JS `storage.clear()` / `cookies.clear()` cannot modify it). When approved, original JS execution terminates immediately (with side-effecting bridges gated even inside `try/catch`) and an offscreen `WKWebView` (non-persistent data store seeded with module cookies, synced back on completion, `forMainFrameOnly: false` by default for nested `<iframe>`s) runs the script and receives results via `window.__bgmParser`. When not approved, the original JS is notified (`{ approved: false, status }` and optional `onDenied`) and continues its own fallback logic.
- `URLSessionSourceHTTPTransport` uses an ephemeral `URLSessionConfiguration` with `httpShouldSetCookies = false` so global `HTTPCookieStorage.shared` never leaks state across modules.
- Each JS execution enforces a sub-request budget (`maxHTTPRequestsPerExecution`, default `25`) and runs off the main thread.
- Module scripts can call `console.log/debug/info/warn/error(...args)` from the entry script, feature functions, and CommonJS helpers. Messages are persisted through `BgmLogger` under `BgmSourceParser`, tagged with `[packageName][JS][functionName]`, and visible in Settings → 查看日志 without configuring `onConsoleLog`. The optional callback remains an additional observer of the original console level and formatted message.
- `console.log/debug` map to verbose (`v`), `info` to `i`, `warn` to `w`, and `error` to `e`. Formatting preserves `undefined`, serializes objects/arrays (including circular references), and includes error stacks when available. Uncaught script loading and invocation failures are also logged at error level with available JavaScript source, line, and stack details.

## Validation Policy

Only syntax and type-level checks (`swiftc -parse`, `swiftc -typecheck`) are run by default. Building and running tests require explicit user approval.
