# Search Source Module Developer Guide

> 中文版文档请参阅：[SOURCE_MODULE_DEVELOPER_GUIDE.zh-CN.md](SOURCE_MODULE_DEVELOPER_GUIDE.zh-CN.md)

This guide covers everything needed to design, code, sign, test, and package a Search Source Module (`.zip`) for **BgmDownloader** (`BgmSourceParser` v1.0.1).

---

## Table of Contents

1. [Overview & Capability Model](#1-overview--capability-model)
2. [ZIP Archive Layout & Packaging Rules](#2-zip-archive-layout--packaging-rules)
3. [Manifest Specification (`manifest.yaml`)](#3-manifest-specification-manifestyaml)
   - [Basic Properties](#31-basic-properties)
   - [Parser Version Range Syntax](#32-parser-version-range-syntax)
   - [Global Runtime, WebView Scripts & Custom Fields](#33-global-runtime-webview-scripts--custom-fields)
   - [Feature 1: Search (`features.search`)](#34-feature-1-search-featuressearch)
   - [Feature 2: Episode List (`features.episodes`)](#35-feature-2-episode-list-featuresepisodes)
   - [Feature 3: Video URL (`features.video`)](#36-feature-3-video-url-featuresvideo)
   - [Custom Extension Features (`features.<custom>`)](#37-custom-extension-features-featurescustom)
   - [YAML Syntax Notes](#38-yaml-syntax-notes)
4. [JavaScript Entry Functions & Data Contracts](#4-javascript-entry-functions--data-contracts)
   - [Exporting Functions](#41-exporting-functions)
   - [`parseSearch(ctx)`](#42-parsesearchctx)
   - [`parseEpisodes(ctx)`](#43-parseepisodesctx)
   - [`parseVideo(ctx)`](#44-parsevideoctx)
5. [Built-in JavaScript Runtime API Reference](#5-built-in-javascript-runtime-api-reference)
   - [`env` — Environment Metadata](#51-env--environment-metadata)
   - [`html` — SwiftSoup CSS Selector DOM API](#52-html--swiftsoup-css-selector-dom-api)
   - [`http` — Follow-up HTTP Client](#53-http--follow-up-http-client)
   - [`storage` — Cross-Feature Persistent Key-Value Store](#54-storage--cross-feature-persistent-key-value-store)
   - [`cookies` — Shared Persistent Cookie Jar](#55-cookies--shared-persistent-cookie-jar)
   - [`codec` & `atob` / `btoa` — Encoding & Hashing](#56-codec--atob--btoa--encoding--hashing)
   - [`url` — URL Resolution & Query Helpers](#57-url--url-resolution--query-helpers)
   - [`require()` — Multi-File JavaScript Modules](#58-require--multi-file-javascript-modules)
   - [`bgm` — Engine Control Signals](#59-bgm--engine-control-signals)
   - [`console` — Diagnostic Logging](#510-console--diagnostic-logging)
   - [Headless Browser (WebView) Support (v1.0.1)](#511-headless-browser-webview-support-v101)
6. [Complete End-to-End Examples](#6-complete-end-to-end-examples)
   - [Example A: Browser-Jump Search Source (No JS)](#61-example-a-browser-jump-search-source-no-js)
   - [Example B: Full Native 3-Stage Source with Play Lines, Groups & Follow-Up API](#62-example-b-full-native-3-stage-source-with-play-lines-groups--follow-up-api)
   - [Example C: Captcha / Cookie-Verified Source](#63-example-c-captcha--cookie-verified-source)
7. [Signing, Update Verification & Packaging](#7-signing-update-verification--packaging)
8. [Limits, Troubleshooting & Best Practices](#8-limits-troubleshooting--best-practices)

---

## 1. Overview & Capability Model

A **Search Source Module** is a self-contained `.zip` archive containing:
- A declarative YAML manifest (`manifest.yaml` or `manifest.yml`) describing metadata, request templates, and supported capabilities.
- Optional module icon (`icon.png` or external URL).
- Optional ES6+ JavaScript scripts (`script.js` and any helper `.js` files) executed inside an isolated Apple `JavaScriptCore` sandbox with CSS-selector HTML DOM parsing (`SwiftSoup`), follow-up HTTP networking, encoding/crypto helpers, and per-module persistent storage.

### Progressive Three-Stage Capability Chain

Every source module participates in up to three progressive stages. At **any** stage, a module may choose either **native parsing** or **in-app WebView fallback** (omitting `features.episodes`, `features.video`, or any `supportsNative...` flag automatically defaults to `false` and falls back to the in-app WebView):

```
Stage 1: Search (Required)
  ├── supportsNativeSearch: false (or omitted) ──► Load in In-App WebView (+ webView.scripts) [Pipeline ends]
  └── supportsNativeSearch: true               ──► Optional WebView Cookie Verification
                                               ──► Native JS `parseSearch(ctx)` ──► [{ title, detailUrl }]
                                                        │
                                                        ▼
Stage 2: Episode List (Optional; defaults to In-App WebView when omitted)
  ├── supportsNativeEpisodes: false / omitted  ─► Open `detailUrl` directly in In-App WebView (+ webView.scripts)
  └── supportsNativeEpisodes: true             ─► Native JS `parseEpisodes(ctx)` ──► Play Lines / Groups / Episodes
                                                        │
                                                        ▼
Stage 3: Video Stream URL (Optional; defaults to In-App WebView when omitted)
  ├── supportsNativeVideo: false / omitted     ──► Open `playPageUrl` in In-App WebView (+ webView.scripts)
  └── supportsNativeVideo: true                ──► Native JS `parseVideo(ctx)` ──► Playable Video URL (+ optional headers)
```

**Manifest dependency rules:**
1. `features.search` (with `request`) **must** always be defined.
2. `features.episodes` and `features.video` are **optional** — if omitted (or if their `supportsNative...` flag is `false`/omitted), the app automatically falls back to the isolated in-app `WKWebView` and injects any scripts configured under `webView.scripts`.

### Shared Per-Module Persistent Storage

Every installed module receives a dedicated persistent JSON store keyed by its `packageName`.
- Anything written via `storage.set(key, value)` or `cookies.set(...)` — as well as cookies extracted from the interactive Cookie Verification WebView or HTTP `Set-Cookie` headers — is **immediately readable by every feature within the same module** (`parseSearch`, `parseEpisodes`, `parseVideo`, and custom extension functions).
- Different `packageName` modules are completely isolated and cannot access each other's storage or cookies.

---

## 2. ZIP Archive Layout & Packaging Rules

Recommended layout inside your `.zip` archive:

```text
my-source.zip
├── manifest.yaml        # Required (or manifest.yml)
├── icon.png             # Optional local icon image referenced by `icon`
├── script.js            # Required when any native feature or cookie check is enabled
├── utils/               # Optional parser helper scripts loaded via require('./utils/crypto')
│   └── crypto.js
├── webview/             # Optional standalone JS files injected into in-app WebView fallback
│   ├── adblock.js
│   └── beautify.js
└── SIGNATURE            # Optional detached Ed25519 cryptographic signature
```

### Packaging Rules
- **Root or Single Wrapper Folder**: `manifest.yaml` (or `manifest.yml`) should be placed at the archive root (`manifest.yaml`). If a user zips a folder instead of its contents (`my-source/manifest.yaml`), the loader also accepts a **single** top-level wrapper directory and resolves all relative paths (`icon`, `script`, `require(...)`, `SIGNATURE`) against that directory.
- **Compression**: Standard ZIP `Stored` (method 0) and `Deflate` (method 8) are supported. Encrypted/password-protected ZIP archives are rejected.
- **Text Encoding**: `manifest.yaml` and all `.js` files **must** be encoded as UTF-8 without BOM.
- **Path Safety**: Paths containing `..` escaping above the module root, leading `/`, backslashes `\`, or null bytes are rejected. macOS Finder metadata (`__MACOSX/`, `.DS_Store`) is ignored automatically.
- **Extraction Limits**: Maximum `512` entries, `16 MB` uncompressed per single file, and `64 MB` total uncompressed size per archive.

---

## 3. Manifest Specification (`manifest.yaml`)

### 3.1 Basic Properties

| Field | Type | Required | Description | Example |
| --- | --- | --- | --- | --- |
| `name` | `String` | **Yes** | Display name of the search source. | `"示例动漫源"` |
| `icon` | `String` | No | Relative path to an icon file inside the ZIP, or an `http(s)://` URL. | `"icon.png"` |
| `packageName` | `String` | **Yes** | Unique reverse-DNS identifier (like Android package name / Apple Bundle ID). Must match `^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_-]*)+$`. Used to isolate persistent storage and verify updates. | `"com.example.animesource"` |
| `versionName` | `String` | **Yes** | Human-readable module version string. | `"1.2.0"` |
| `versionCode` | `Int` | **Yes** | Positive integer (`>= 1`) monotonically incremented on every release. Updates require `new.versionCode > old.versionCode`. | `3` |
| `compatibleParserVersion` | `String` | **Yes** | SemVer range specifying compatible `BgmSourceParser` versions (current parser is `1.0.1`). | `"^1.0.1"` |
| `description` | `String` | No | Brief introduction to the search source (defaults to `""`). | `"高清番剧搜索源"` |
| `developer` | `String` | **Yes** | Developer or maintainer name. | `"Alice"` |
| `signature` | `String` or `Map` | No (Recommended) | Publisher signature info used to verify integrity and prevent update hijacking. Supports Ed25519 (`"ed25519:<base64PublicKey>"`) or publisher token string. See [Section 7](#7-signing-update-verification--packaging). | `"ed25519:MCowBQ..."` |
| `updateUrl` | `String` (URL) | No | HTTP/HTTPS URL used by the source manager to check for module updates. | `"https://example.com/source/update.yaml"` |
| `developerUrl` | `String` (URL) | No | Official website of the module developer. | `"https://github.com/example"` |
| `homepageUrl` | `String` (URL) | No | Official website of the target search source itself. | `"https://anime.example.com"` |

### 3.2 Parser Version Range Syntax

`compatibleParserVersion` supports standard SemVer range expressions:

| Expression | Meaning | Matches `1.0.0`? |
| --- | --- | --- |
| `"^1.0.0"` | `>=1.0.0 <2.0.0` (compatible 1.x releases; **recommended**) | Yes |
| `"~1.0.0"` | `>=1.0.0 <1.1.0` (patch updates only) | Yes |
| `">=1.0.0 <2.0.0"` | Explicit lower and upper comparator set (AND) | Yes |
| `"1.0.0 - 1.5.0"` | Inclusive hyphen range (`>=1.0.0 <=1.5.0`) | Yes |
| `"1.x"` or `"1.*"` | Any `1.minor.patch` version | Yes |
| `"*"` | Any parser version | Yes |
| `"^1.0.0 \|\| ^2.0.0"` | Logical OR across multiple ranges | Yes |

### 3.3 Global Runtime, WebView Scripts & Custom Fields

| Field | Type | Default | Description |
| --- | --- | --- | --- |
| `script` | `String` | `"script.js"` | Relative path to the native parser JavaScript file inside the ZIP. Required only if a native feature or cookie check is enabled. |
| `userAgent` | `String` | Built-in iOS Safari UA | Module-wide default `User-Agent` header. Individual features can override this via their own `userAgent` key. |
| `webView` | `Map` | `{}` | In-app WebView user script configuration (`webView.scripts`) for ad-blocking, popup suppression, and page beautification during WebView fallback. |
| `extra` | `Map` | `{}` | Arbitrary custom key-value metadata for future extensions. Accessible in JavaScript via `env.manifest.extra`. Any unrecognized top-level keys are also preserved. |

#### In-App WebView User Scripts (`webView.scripts`)

When any stage (`search`, `episodes`, or `video`) falls back to the in-app `WKWebView`, the app automatically injects the standalone `.js` files declared in `webView.scripts`. Keep ad-blocking and page-beautification logic split across dedicated `.js` files (e.g. `webview/adblock.js`, `webview/beautify.js`); inline JS strings in `manifest.yaml` and reusing the parser entry `script.js` are rejected. Each file is automatically wrapped in an isolated IIFE so top-level `const`/`let` variables across multiple `.js` files never collide.

```yaml
webView:
  scripts:
    - "webview/adblock-css.js"                  # Shorthand: inject at documentEnd, main frame only, all stages
    - path: "webview/hide-popups.js"            # Full configuration
      injectionTime: "documentStart"            # "documentStart" | "documentEnd" (default: "documentEnd")
      forMainFrameOnly: true                    # Default: true; set false to also inject into player <iframe>s
      stages: ["search", "episodes", "video"]   # Optional: restrict to specific fallback stages
      match:                                    # Optional URL wildcards (* matches any chars; ://*. matches apex + subdomains)
        - "*://*.example.com/*"
      exclude:                                  # Optional URL exclusion wildcards
        - "*://*.example.com/account/*"
```

### 3.4 Feature 1: Search (`features.search`)

`features.search` is **mandatory** for every module.

```yaml
features:
  search:
    supportsNativeSearch: true
    requiresCookieVerification: false
    userAgent: "Mozilla/5.0 ..."          # Optional override
    skipInitialFetch: false               # Optional (default: false)
    function: "parseSearch"               # Optional (default: "parseSearch")
    failureMessageFunction: "formatSearchFailure" # Optional JS hook name for customizing failure messages
    messages:                             # Optional static custom messages (omitted keys use app defaults)
      empty: "未找到番剧，请尝试缩短关键词。"
      cookieVerification: "该站点需要人机验证，点击此处前往验证。"
      cookieVerificationRetry: "验证状态未生效，请点击重新验证。"
      error: "搜索失败，请稍后重试。"
    request:
      url: "https://anime.example.com/search"
      method: "GET"                       # "GET" or "POST"
      keywordParam: "wd"                  # Query/form key for keyword (or use {keyword} in url/bodyTemplate)
      extraParams:
        type: "anime"
      bodyEncoding: "form"                # For POST: "form" | "json" | "raw"
      bodyTemplate: null                  # Optional template when bodyEncoding is "json" or "raw"
      headers:
        Referer: "https://anime.example.com/"
      encoding: "utf-8"                   # Optional charset: "utf-8", "gbk", "gb18030", "big5", "shift_jis", "euc-jp"
    cookieVerification:                   # Required when requiresCookieVerification is true
      url: "https://anime.example.com/verify"
```

#### Field Rules for `features.search`
- `supportsNativeSearch` (`Bool`, **Required**):
  - When `false`: The parser does not run JavaScript for search. Instead, it resolves `request` with the search keyword and returns a browser navigation action (`GET` URL or `POST` form request) so the app loads the search page in the in-app WebView.
  - When `true`: The parser performs the initial HTTP request defined in `request` (unless `skipInitialFetch: true`, automatically attaching stored module cookies) and invokes `function` (`parseSearch(ctx)`) in JavaScript.
- `requiresCookieVerification` (`Bool`, default `false`):
  - Only allowed when `supportsNativeSearch: true`.
  - When `true`, `cookieVerification.url` **must** be configured. Cookie validity or expiration is detected directly by `parseSearch` (and `parseEpisodes` / `parseVideo`) — for example via `cookies.get(...)`, `ctx.status`, or `ctx.html` — which calls `bgm.requireCookieVerification(reason?)` or `bgm.invalidateCookiesAndRequireVerification(reason?)`. The app opens an isolated `WKWebView` at `cookieVerification.url` using the source's `userAgent`; once the user finishes the challenge and taps "完成验证", all resulting cookies are saved into persistent storage and the interrupted request retries.
- `request` (`Map`, **Required**):
  - Either specify `keywordParam` (e.g. `keywordParam: "q"`) **or** embed `{keyword}` (URL/JSON-escaped) / `{rawKeyword}` (unmodified) inside `url` or `bodyTemplate`.
  - `method`: `"GET"` (default) or `"POST"`.
  - `bodyEncoding` (used when `method: "POST"`):
    - `"form"` (default): Encodes `keywordParam` + `extraParams` as `application/x-www-form-urlencoded`. Also supports generating an auto-submitting HTML `<form>` when `supportsNativeSearch: false`.
    - `"json"`: Sends `application/json` (either serializing parameters as a JSON object, or substituting `{keyword}` into `bodyTemplate`).
    - `"raw"`: Sends `bodyTemplate` verbatim with `{keyword}` / `{rawKeyword}` replaced.
    - `encoding`: Response text charset override (e.g. `"gbk"` for legacy GBK/GB18030 Chinese pages). When omitted, auto-detects from HTTP `Content-Type` header, UTF-8, GB18030, and ISO-8859-1.
- `messages` (`Map`, optional) & `failureMessageFunction` (`String`, optional):
  - All customization is optional; omitting them preserves the app's built-in Chinese copy.
  - Resolution priority: explicit dynamic JS message (`bgm.failSearch(msg)`, `parseSearch` returning `{ items: [], message }` or `{ message }`, or `bgm.requireCookieVerification(reason)`) > optional JS hook `formatSearchFailure(ctx)` (receiving `{ reason, keyword, errorCode, errorMessage, defaultMessage }` where `reason` is `"empty"`, `"cookieVerification"`, `"cookieVerificationRetry"`, or `"error"`) > static `features.search.messages.<reason>` > app default.

### 3.5 Feature 2: Episode List (`features.episodes`)

**Optional.** When omitted or `supportsNativeEpisodes: false`, selecting a search result opens `detailUrl` directly in the in-app WebView (skipping the empty native player screen) and injects configured `webView.scripts`.

```yaml
  episodes:
    supportsNativeEpisodes: true
    userAgent: "Mozilla/5.0 ..."          # Optional override
    headers:
      Referer: "https://anime.example.com/"
    encoding: "utf-8"                     # Optional response charset
    skipInitialFetch: false               # Optional (default: false)
    function: "parseEpisodes"             # Optional (default: "parseEpisodes")
```

- When `supportsNativeEpisodes: false`: The parser returns a browser jump action pointing to the item's `detailUrl` so the user selects episodes in the browser.
- When `supportsNativeEpisodes: true`: The parser fetches `detailUrl` (passing `userAgent`, `headers`, and stored module cookies) and invokes `parseEpisodes(ctx)`.

### 3.6 Feature 3: Video URL (`features.video`)

**Optional.** When omitted or `supportsNativeVideo: false`, selecting an episode opens `playPageUrl` in the in-app WebView and injects configured `webView.scripts`.

```yaml
  video:
    supportsNativeVideo: true
    userAgent: "Mozilla/5.0 ..."          # Optional override
    headers:
      Referer: "https://anime.example.com/"
    encoding: "utf-8"                     # Optional response charset
    skipInitialFetch: false               # Optional (default: false)
    function: "parseVideo"                # Optional (default: "parseVideo")
```

- When `supportsNativeVideo: false`: The parser returns a browser jump action pointing to the episode's `playPageUrl` so the user watches in the browser.
- When `supportsNativeVideo: true`: The parser fetches `playPageUrl` (passing `userAgent`, `headers`, and stored module cookies) and invokes `parseVideo(ctx)`.

### 3.7 Custom Extension Features (`features.<custom>`)

To keep modules forward-extensible, additional keys under `features:` are automatically registered as custom extension features:

```yaml
  danmaku:
    function: "fetchDanmaku"
    userAgent: "CustomUA/1.0"
```

Host code can execute them via `session.executeExtension(featureName: "danmaku", input: ...)` with full access to the same `http`, `html`, `storage`, and `cookies` runtime.

### 3.8 YAML Syntax Notes

- **Use spaces, never tabs (`\t`)**, for indentation (2 spaces recommended).
- Always wrap strings starting with special YAML characters (`*`, `^`, `~`, `>=`, `{`, `[`, `@`) in quotes — for example, write `compatibleParserVersion: "^1.0.0"`, not `^1.0.0` (though plain `^1.0.0` is also accepted by the built-in parser, quoting version ranges and URLs is best practice).
- `#` starts a comment only when preceded by whitespace or at the beginning of a line, so unquoted URLs with fragments like `https://example.com/page#top` are preserved intact.
- Multi-line descriptions can use `|-` (literal block without trailing newline) or `>-` (folded paragraph).

---

## 4. JavaScript Entry Functions & Data Contracts

### 4.1 Exporting Functions

Entry functions can be declared either as **top-level global functions** in `script.js`:

```javascript
function parseSearch(ctx) { /* ... */ }
function parseEpisodes(ctx) { /* ... */ }
function parseVideo(ctx) { /* ... */ }
```

or exported via **CommonJS `module.exports` / `exports`**:

```javascript
module.exports = {
  parseSearch,
  parseEpisodes,
  parseVideo
};
```

---

### 4.2 `parseSearch(ctx)`

Transforms the search response (and any follow-up HTTP requests) into minimal structured search entries.

#### Input `ctx`
```javascript
{
  keyword: "葬送的芙莉莲",
  url: "https://anime.example.com/search?wd=%E8%91%AC...", // Final URL after redirects
  status: 200,                                              // 0 if skipInitialFetch: true
  headers: { "Content-Type": "text/html; charset=utf-8" },
  html: "<!doctype html>...",                               // Decoded response body ("" if skipInitialFetch: true)
  userAgent: "Mozilla/5.0 ...",
  request: {
    url: "https://anime.example.com/search?wd=...",
    method: "GET",
    headers: { "User-Agent": "Mozilla/5.0 ..." },
    parameters: { wd: "葬送的芙莉莲" }
  }
}
```

#### Return Value
Return an array of objects (or `{ items: [...] }`) where each item has:
- `title` (`String`, **Required**, non-empty): Anime / entry title.
- `detailUrl` (`String`, **Required**; aliases `detailURL` and `url` also accepted): Full or relative link to the entry's detail page. Relative paths like `"/bangumi/1024.html"` are automatically resolved against `ctx.url`.

*(Note: Do not spend extra requests scraping cover images or metadata here; only `title` and `detailUrl` are required.)*

```javascript
function parseSearch(ctx) {
  const doc = html.parse(ctx.html, ctx.url);
  return doc.select(".search-list .item a.title").map(a => ({
    title: a.text().trim(),
    detailUrl: a.absUrl("href")
  }));
}
```

---

### 4.3 `parseEpisodes(ctx)`

Extracts play lines (if any), episode groups (if any), and the episode list with play page URLs.

#### Input `ctx`
```javascript
{
  detailUrl: "https://anime.example.com/bangumi/1024.html", // Input URL from Stage 1
  url: "https://anime.example.com/bangumi/1024.html",       // Final URL after redirects
  status: 200,
  headers: { ... },
  html: "<!doctype html>...",
  userAgent: "Mozilla/5.0 ..."
}
```

#### Flexible Return Shapes

Depending on how the target site organizes episodes, return **any** of the four formats below — the engine normalizes all of them into `SourceEpisodeCatalog`:

1. **Play Lines + Episode Groups + Episodes** (Full hierarchy):
   ```javascript
   return {
     lines: [
       {
         name: "线路一 (HD)",
         groups: [
           {
             name: "正片",
             episodes: [
               { title: "第01话", playPageUrl: "/play/1024-1-1.html" },
               { title: "第02话", playPageUrl: "/play/1024-1-2.html" }
             ]
           },
           {
             name: "OVA",
             episodes: [
               { title: "OVA 1", playPageUrl: "/play/1024-1-ova1.html" }
             ]
           }
         ]
       }
     ]
   };
   ```

2. **Play Lines + Episodes** (Site has lines/routes, but no sub-groups):
   ```javascript
   return {
     lines: [
       {
         name: "主线路",
         episodes: [
           { title: "第01话", playPageUrl: "/play/1024-1.html" }
         ]
       },
       {
         name: "备用线路",
         episodes: [
           { title: "第01话", playPageUrl: "/play/1024-b-1.html" }
         ]
       }
     ]
   };
   ```

3. **Episode Groups + Episodes** (Site groups TV/OVA, but has only one Unnamed line):
   ```javascript
   return {
     groups: [
       {
         name: "TV本篇",
         episodes: [{ title: "第01话", playPageUrl: "/play/1024-1.html" }]
       }
     ]
   };
   ```

4. **Flat Episode List** (No play lines and no groups):
   ```javascript
   return [
     { title: "第01话", playPageUrl: "/play/1024-1.html" },
     { title: "第02话", playPageUrl: "/play/1024-2.html" }
   ];
   // (Returning `{ episodes: [...] }` is also accepted.)
   ```

*(Aliases accepted on episode items: `title` or `name`; `playPageUrl`, `playPageURL`, or `url`.)*

---

### 4.4 `parseVideo(ctx)`

Extracts a directly playable video stream URL (such as `.m3u8` or `.mp4`) from the play page.

#### Input `ctx`
```javascript
{
  playPageUrl: "https://anime.example.com/play/1024-1-1.html",
  url: "https://anime.example.com/play/1024-1-1.html",
  status: 200,
  headers: { ... },
  html: "<!doctype html>...",
  userAgent: "Mozilla/5.0 ..."
}
```

#### Return Value

Return either:
- A direct URL string:
  ```javascript
  return "https://cdn.example.com/videos/1024/ep01/index.m3u8";
  ```
- Or an object with `url` (and optional `headers` needed by the media player/downloader, such as `Referer` or `User-Agent`):
  ```javascript
  return {
    url: "https://cdn.example.com/videos/1024/ep01/index.m3u8",
    headers: {
      Referer: ctx.url,
      "User-Agent": ctx.userAgent
    }
  };
  ```

---

## 5. Built-in JavaScript Runtime API Reference

Scripts run on Apple's `JavaScriptCore` engine (ES6+ syntax: `const`/`let`, arrow functions, template literals, destructuring, `Map`/`Set`, `RegExp`, `JSON`, etc.). Note that browser DOM globals like `window` or `XMLHttpRequest` do not exist; use the purpose-built globals below instead.

### 5.1 `env` — Environment Metadata

Read-only frozen object containing current module and parser metadata:

```javascript
env.packageName    // "com.example.animesource"
env.sourceName     // "示例动漫源"
env.versionName    // "1.2.0"
env.versionCode    // 3
env.parserVersion  // "1.0.1"
env.userAgent      // Effective User-Agent for the current feature call
env.manifest       // Full parsed manifest.yaml object (including env.manifest.extra)
```

---

### 5.2 `html` — SwiftSoup CSS Selector DOM API

Powered natively by `SwiftSoup`.

#### Parsing
- `html.parse(rawHtml, baseUrl = "")` → `Element` (full HTML document)
- `html.parseFragment(rawHtml, baseUrl = "")` → `Element` (HTML body fragment)

> **Tip**: Always pass `ctx.url` as the second argument `baseUrl` so `.absUrl("href")` and `.absUrl("src")` resolve relative paths automatically!

#### `Element` Methods

| Method | Return Type | Description |
| --- | --- | --- |
| `el.select(cssSelector)` | `Array<Element>` | Finds all descendant elements matching `cssSelector`. Returns a native JS Array (supports `.map`, `.filter`, `.find`). |
| `el.selectFirst(cssSelector)` | `Element \| null` | Returns the first matching element, or `null` if none match. |
| `el.text()` | `String` | Combined normalized text of this element and all its descendants. |
| `el.ownText()` | `String` | Text owned directly by this element, excluding child element text. |
| `el.html()` | `String` | Inner HTML string. |
| `el.outerHtml()` | `String` | Outer HTML string (including this element's own tag). |
| `el.data()` | `String` | Unescaped raw content inside `<script>` or `<style>` tags. |
| `el.attr(name)` | `String` | Attribute value, or `""` when missing. |
| `el.hasAttr(name)` | `Boolean` | Whether attribute `name` exists. |
| `el.absUrl(attrName = "href")` | `String` | Resolves the URL in `attrName` against `baseUrl` (handles relative paths, `//cdn...`, and non-ASCII paths). |
| `el.tagName()` | `String` | Tag name (e.g. `"a"`, `"div"`). |
| `el.id()` | `String` | Element `id` attribute, or `""`. |
| `el.hasClass(className)` | `Boolean` | Whether the element has `className`. |
| `el.parent()` | `Element \| null` | Parent element, or `null`. |
| `el.children()` | `Array<Element>` | Direct child elements. |
| `el.nextSibling()` | `Element \| null` | Next sibling element, or `null`. |
| `el.prevSibling()` | `Element \| null` | Previous sibling element, or `null`. |

#### Supported CSS Selectors (SwiftSoup)
- Tag, ID, Class: `div`, `#player`, `.episode-list`, `a.item`
- Hierarchy: `ul.list > li`, `div.box a`, `h2 + ul`, `h2 ~ div`
- Attributes: `a[href]`, `a[href^="/play/"]`, `a[href$=".html"]`, `div[data-vid*="m3u8"]`
- Pseudo-selectors: `li:first-child`, `li:last-child`, `li:nth-child(2)`, `div:has(a.ep)`, `a:not(.disabled)`, `span:contains(正片)`

---

### 5.3 `http` — Follow-up HTTP Client

Every parser function (`parseSearch`, `parseEpisodes`, `parseVideo`, custom extensions) can issue follow-up HTTP requests synchronously on the engine's background worker thread.

- `http.get(url, options?)` → `HttpResponse`
- `http.post(url, body?, options?)` → `HttpResponse`
- `http.request(options)` → `HttpResponse`

#### Request `options`

```javascript
const resp = http.request({
  url: "https://anime.example.com/api/v1/video",
  method: "POST",                   // "GET" (default), "POST", "PUT", "HEAD", etc.
  params: { t: Date.now() },        // Appended to URL query string
  headers: {
    Referer: "https://anime.example.com/",
    "X-Requested-With": "XMLHttpRequest"
  },
  // Choose ONE body helper for POST/PUT:
  form: { id: "1024", line: "1" },  // Sets application/x-www-form-urlencoded automatically
  // json: { id: 1024 },            // Sets application/json; charset=utf-8 automatically
  // body: "raw string payload",    // Raw UTF-8 body string
  // bodyBase64: "...",             // Raw binary body in Base64
  encoding: "utf-8",                // Optional response charset ("utf-8", "gbk", "shift_jis", ...)
  timeout: 20,                      // Timeout in seconds (default: 20)
  followRedirects: true,            // Follow 3xx redirects (default: true)
  includeCookies: true,             // Attach stored module cookies automatically (default: true)
  saveCookies: true                 // Persist response Set-Cookie headers to module store (default: true)
});
```

> Note: In `http.post(url, body, options)`, passing a plain object as `body` submits it as `form` (`application/x-www-form-urlencoded`) by default; to send JSON, pass `http.post(url, null, { json: { id: 1024 } })`.

#### `HttpResponse` Properties & Methods

| Property / Method | Type | Description |
| --- | --- | --- |
| `resp.status` | `Number` | HTTP status code (e.g. `200`, `302`, `403`). |
| `resp.ok` | `Boolean` | `true` when `status >= 200 && status < 300`. |
| `resp.url` | `String` | Final URL (after redirects if `followRedirects: true`). |
| `resp.headers` | `Object` | Response headers dictionary. |
| `resp.header(name)` | `String \| null` | Case-insensitive header lookup (e.g. `resp.header("location")`). |
| `resp.body` | `String` | Decoded text body. |
| `resp.bodyBase64` | `String` | Raw response bytes encoded as Base64. |
| `resp.json()` | `Any` | Parses `resp.body` with `JSON.parse`. |
| `resp.dom()` | `Element` | Shortcut for `html.parse(resp.body, resp.url)`. |

---

### 5.4 `storage` — Cross-Feature Persistent Key-Value Store

Persisted atomically on disk per `packageName` and shared across all functions in the module. Supports any JSON-serializable value (`String`, `Number`, `Boolean`, `Array`, `Object`).

```javascript
storage.set("apiToken", { token: "abc", expiresAt: Date.now() + 3600_000 });
const cached = storage.get("apiToken", null); // Second parameter is optional default value
const exists = storage.has("apiToken");       // true
const allKeys = storage.keys();               // ["apiToken"]
const snapshot = storage.getAll();            // { apiToken: { ... } }
storage.remove("apiToken");                   // Removes single key (passing null/undefined to set() also removes)
storage.clear();                              // Clears all key-value entries (does not clear cookies)
```

---

### 5.5 `cookies` — Shared Persistent Cookie Jar

Shared across `WKWebView` Cookie Verification, automatic `http` requests, and all JS functions in the module.

```javascript
const clearance = cookies.get("cf_clearance");                       // Optional 2nd arg: targetUrl
const allMap = cookies.getAll("https://anime.example.com");          // { cf_clearance: "...", ... }
const headerStr = cookies.getHeader("https://anime.example.com");    // "cf_clearance=...; sid=..."

cookies.set("adult_confirm", "1", {
  domain: "anime.example.com",
  path: "/",
  secure: true
});

cookies.remove("adult_confirm", "anime.example.com");
cookies.clear();
```

---

### 5.6 `codec` & `atob` / `btoa` — Encoding & Hashing

Native `CryptoKit` and UTF-8 encoding utilities commonly needed when decoding obfuscated video player configs or signing API requests:

| Function | Description |
| --- | --- |
| `btoa(str)` / `codec.base64Encode(str)` | UTF-8 string → standard Base64 string. |
| `atob(b64)` / `codec.base64Decode(b64)` | Standard or URL-safe Base64 string → UTF-8 string. |
| `codec.hexEncode(str)` | UTF-8 string → lowercase hex string. |
| `codec.hexDecode(hex)` | Hex string → UTF-8 string. |
| `codec.urlEncode(str)` | Percent-encodes a query/form component (`RFC 3986` unreserved characters preserved). |
| `codec.urlDecode(str)` | Decodes `+` and `%XX` percent escapes. |
| `codec.md5(str)` | Lowercase 32-char hex MD5 digest of UTF-8 `str`. |
| `codec.sha1(str)` | Lowercase 40-char hex SHA-1 digest of UTF-8 `str`. |
| `codec.sha256(str)` | Lowercase 64-char hex SHA-256 digest of UTF-8 `str`. |
| `codec.hmacSha256(message, secret)` | Lowercase 64-char hex HMAC-SHA256 authentication code. |

---

### 5.7 `url` — URL Resolution & Query Helpers

```javascript
url.resolve("../play/1.html", "https://anime.example.com/vod/10.html");
// -> "https://anime.example.com/play/1.html"

url.parseQuery("https://anime.example.com/watch?id=10&ep=2#player");
// -> { id: "10", ep: "2" }

url.buildQuery({ id: 10, q: "芙莉莲" });
// -> "id=10&q=%E8%8A%99%E8%8E%89%E8%8E%B2"
```

---

### 5.8 `require()` — Multi-File JavaScript Modules

Split complex logic across multiple `.js` files inside your ZIP archive and load them with CommonJS `require()`:

```javascript
// utils/decryptPlayer.js
exports.extractPlayerConfig = function(scriptText) {
  const match = scriptText.match(/var\s+player_aaaa\s*=\s*(\{[\s\S]*?\})\s*;/);
  return match ? JSON.parse(match[1]) : null;
};

// script.js
const { extractPlayerConfig } = require("./utils/decryptPlayer"); // `.js` suffix is optional
```

---

### 5.9 `bgm` — Engine Control Signals

- `bgm.manifest`: Shortcut to `env.manifest`.
- `bgm.stage`: Current native parsing stage (`"search"`, `"episodes"`, `"video"`, or `null` inside custom extensions).
- `bgm.headless`: Frozen helper exposing `stages` (`{ SEARCH, EPISODES, VIDEO }`), `contracts` (standard callback contracts keyed by stage), and `contractFor(stage)`.
- `bgm.requestHeadlessWebView(options)`: Requests permission to hand off the current native stage (`search`, `episodes`, or `video`) to an offscreen headless `WKWebView` (see [Section 5.11](#511-headless-browser-webview-support-v101)).
- `bgm.requireCookieVerification(reason?)`: Immediately aborts the current script execution and tells the host app to present the Cookie Verification WebView (requires `features.search.cookieVerification` to be configured in `manifest.yaml`).
- `bgm.invalidateCookiesAndRequireVerification(reason?)`: Clears expired/banned cookies from the module's persistent cookie jar and immediately triggers WebView cookie verification. Useful when a site's WAF invalidates a session mid-browsing!
- `bgm.failSearch(message)`: Immediately stops `parseSearch` and surfaces `message` directly to the user in the source search list (without exposing raw JS stack traces).

---

### 5.10 `console` — Diagnostic Logging

```javascript
console.log("Parsed items:", items.length);
console.debug("Response:", { status: ctx.status, url: ctx.url });
console.info("Selected API mirror:", mirror);
console.warn("Fallback selector used");
console.error("Unexpected player payload:", raw);
```

These methods accept multiple arguments and work in entry scripts, feature functions, and helpers loaded with `require()`. Objects and arrays are serialized as JSON, circular references appear as `[Circular]`, and `Error` values include their stack when available. Logging `undefined` preserves the literal `undefined`.

Logs are automatically saved to the application's log store. After triggering the source feature, open **设置 → 查看日志**, select module **BgmSourceParser**, and search for the source's `packageName` or your message. Each message starts with `[packageName][JS][functionName]`; `functionName` identifies the current parser invocation, including messages printed while its scripts load. `console.log/debug` use level **v**, `info` uses **i**, `warn` uses **w**, and `error` uses **e**. Select **全部** to see all levels. Tap an entry to inspect the full message, including multiline stacks, or export logs using the viewer's share button. Logs follow the retention period configured in Settings.

No host configuration is required. `SourceJSRuntimeConfiguration.onConsoleLog`, when supplied, additionally receives the original console method name (`log`, `debug`, `info`, `warn`, or `error`) and the formatted message without the host prefix. Uncaught script loading or invocation errors are also saved at error level with available source, line, and stack details; these runtime failures do not trigger the console callback.

The viewer shows a snapshot captured when opened. After producing additional logs, return to Settings and reopen 查看日志 to load the latest entries.

---

### 5.11 Headless Browser (WebView) Support (v1.0.1)

Native JavaScript in **all three core stages** (`parseSearch`, `parseEpisodes`, and `parseVideo`) may request execution inside an offscreen headless `WKWebView`. Calling `bgm.requestHeadlessWebView` from custom extension features or with a mismatched `stage` throws an error.

#### First-Time User Authorization (Per Module)
- On a module's **first** headless WebView call, the app presents a native confirmation alert showing the module name (`“<sourceName>”想使用“浏览器”`).
- **Allow**: Persisted per `packageName`; subsequent calls proceed without prompting again.
- **Deny**: Persisted per `packageName`; subsequent calls are permanently denied without prompting again.
- Clearing persistent data (`SourceDetailViewController` → 清空持久化数据与 Cookie) or uninstalling the module resets the saved decision. Calling `storage.clear()` or `cookies.clear()` from JavaScript **cannot** clear or alter authorization.

#### Request Parameters (`bgm.requestHeadlessWebView(options)`)

| Field | Type | Required | Description |
| --- | --- | --- | --- |
| `stage` | `String` | **Yes** | Must match `bgm.stage` (`"search"`, `"episodes"`, or `"video"`). |
| `script` | `String` | One of `script` / `scriptPath` | Inline JavaScript executed inside the headless WebView. |
| `scriptPath` | `String` | One of `script` / `scriptPath` | Relative `.js` path inside the `.zip` archive (resolved from the entry script directory, then archive root). |
| `contract` | `Object` | Recommended | Explicit callback contract from `bgm.headless.contractFor(stage)` (validated for matching `stage` and `resultType`). |
| `url` | `String` | No | Target `http(s)` URL override (defaults to the current stage's request URL). |
| `method` / `headers` / `body` | Various | No | Optional request overrides (defaults inherit the current stage request). |
| `html` | `String` | No | Optional HTML string loaded directly with `url` as base URL. |
| `userAgent` | `String` | No | Optional `User-Agent` override. |
| `injectionTime` | `String` | No | `"documentStart"` or `"documentEnd"` (default). |
| `forMainFrameOnly` | `Boolean` | No | Defaults to **`false`** so the script runs inside nested `<iframe>`s as well as the main frame. |
| `timeout` | `Number` | No | Timeout in seconds (default `30`, clamped to `1...120`). |
| `args` | `Any` | No | JSON-serializable arguments passed to WebView as `window.__bgmParser.args`. |
| `onDenied` | `Function` | No | Optional callback invoked synchronously when authorization is not approved. |

#### Execution Control
- **When approved**: The parser launches the headless `WKWebView` (with an isolated non-persistent data store pre-seeded with the module's cookies, syncing cookies back on completion) and **immediately stops executing the original JavaScript** (subsequent statements and side-effecting bridges are blocked even if wrapped in `try/catch`).
- **When denied / unavailable**: No WebView is started; `bgm.requestHeadlessWebView` invokes `options.onDenied(result)` (if provided) and returns `{ approved: false, status: "denied" | "unavailable", stage }` so the original JS continues its own fallback logic.

#### Parser-to-WebView Callback Interface (`window.__bgmParser`)
Injected at `documentStart` into the main frame and **every nested `<iframe>`** (also aliased to `window.bgmParser` if undefined):
- `window.__bgmParser.version` (`"1.0.1"`), `stage`, `isMainFrame`, `frameUrl`, `args`, `contract`
- `window.__bgmParser.resolve(result)` — Generic result callback (decoded using the stage's parser schema).
- `window.__bgmParser.resolveSearch(result)` — `SearchResult`: `[{ title, detailUrl }]`, `{ items: [...], message? }`, or `{ message }`.
- `window.__bgmParser.resolveEpisodes(result)` — `EpisodeCatalog`: `{ lines }`, `{ groups }`, `{ episodes }`, or `[{ title, playPageUrl }]`.
- `window.__bgmParser.resolveVideo(result)` — `VideoStream`: URL string or `{ url, headers? }`.
- `window.__bgmParser.reject(errorOrMessage)` — Aborts the headless run with an error.
- `window.__bgmParser.failSearch(message)` — Reports a custom user-facing search failure message.
- `window.__bgmParser.requireCookieVerification(reason?)` / `invalidateCookiesAndRequireVerification(reason?)`.
- `window.__bgmParser.log(level, ...args)` (plus automatic `console.*` forwarding to `BgmLogger`).
- `window.__bgmParser.broadcastToFrames(data)` / `onFrameMessage(callback)` — Cross-frame `postMessage` helper for coordinating main frame and nested `<iframe>`s.

```javascript
function parseVideo(ctx) {
  const res = bgm.requestHeadlessWebView({
    stage: bgm.stage, // "video"
    contract: bgm.headless.contractFor("video"),
    args: { playPageUrl: ctx.playPageUrl },
    script: `
      if (!window.__bgmParser.isMainFrame) {
        const video = document.querySelector('video[src], source[src]');
        if (video) {
          const src = video.getAttribute('src');
          window.__bgmParser.resolveVideo({ url: src, headers: { Referer: window.__bgmParser.frameUrl } });
        }
      }
    `
  });

  // Reached only when the user denied (or could not grant) headless WebView permission:
  if (!res.approved) {
    // Continue original static HTML / API fallback logic
    return fallbackStaticParse(ctx);
  }
}
```

---

## 6. Complete End-to-End Examples

### 6.1 Example A: In-App WebView Search Source (+ Optional Ad-Block Scripts)

Use this when a site relies heavily on client-side SPA rendering or complex DRM, and you want BgmDownloader to load the site inside the built-in WebView with optional ad-blocking and page-beautification `.js` files. **No parser `script.js`, `episodes`, or `video` configuration is required.**

`manifest.yaml`:
```yaml
name: "示例网页模式源"
icon: "icon.png"
packageName: "com.example.webviewsource"
versionName: "1.0.0"
versionCode: 1
compatibleParserVersion: "^1.0.0"
description: "通过内置 WebView 打开搜索页并自动注入去广告与美化脚本"
developer: "ExampleDev"
signature: "publisher-token-example-v1"
homepageUrl: "https://anime.example.com"

webView:
  scripts:
    - path: "webview/adblock.js"
      injectionTime: "documentStart"
    - path: "webview/beautify.js"
      injectionTime: "documentEnd"

features:
  search:
    supportsNativeSearch: false
    request:
      url: "https://anime.example.com/search"
      method: "GET"
      keywordParam: "keyword"
      extraParams:
        channel: "bangumi"
```

*(If the target site uses `POST` form submission for search, change `method: "POST"` and `bodyEncoding: "form"` — the engine builds both the `POST` `URLRequest` and an auto-submitting HTML form for browser views.)*

---

### 6.2 Example B: Full Native 3-Stage Source with Play Lines, Groups & Follow-Up API

A typical MacCMS / multi-route anime site where:
1. Search returns HTML cards.
2. Detail page has multiple play lines (`线路一`, `线路二`), each containing tabs/groups or episode links.
3. Play page embeds an obfuscated `player_aaaa` JSON object whose `url` is Base64-encoded and requires a follow-up API call with an MD5 signature to obtain the real `.m3u8` URL.

`manifest.yaml`:
```yaml
name: "示例全原生番剧源"
icon: "icon.png"
packageName: "com.example.fullnative"
versionName: "1.0.0"
versionCode: 1
compatibleParserVersion: "^1.0.0"
description: "支持原生搜索、多线路选集与原生 m3u8 视频流解析"
developer: "ExampleDev"
signature: "ed25519:MCowBQYDK2VwAyEAz6X0examplePublicKeyReplaceMe0000000="
updateUrl: "https://example.com/modules/fullnative/update.yaml"
developerUrl: "https://example.com"
homepageUrl: "https://vod.example.com"

script: "script.js"
userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1"

features:
  search:
    supportsNativeSearch: true
    requiresCookieVerification: false
    request:
      url: "https://vod.example.com/vodsearch/-------------.html"
      method: "GET"
      keywordParam: "wd"
      headers:
        Referer: "https://vod.example.com/"

  episodes:
    supportsNativeEpisodes: true
    headers:
      Referer: "https://vod.example.com/"

  video:
    supportsNativeVideo: true
    headers:
      Referer: "https://vod.example.com/"
```

`script.js`:
```javascript
function parseSearch(ctx) {
  const doc = html.parse(ctx.html, ctx.url);
  return doc.select(".module-search-item").map(card => {
    const titleLink = card.selectFirst(".video-info-header h3 a");
    if (!titleLink) return null;
    return {
      title: titleLink.text().trim(),
      detailUrl: titleLink.absUrl("href")
    };
  }).filter(Boolean);
}

function parseEpisodes(ctx) {
  const doc = html.parse(ctx.html, ctx.url);
  const tabHeaders = doc.select(".module-tab-item span");
  const playlistBoxes = doc.select(".module-player-list");

  const lines = playlistBoxes.map((box, idx) => {
    const lineName = tabHeaders[idx] ? tabHeaders[idx].text().trim() : `线路 ${idx + 1}`;
    const episodes = box.select("a.module-play-list-link").map(a => ({
      title: a.text().trim(),
      playPageUrl: a.absUrl("href")
    }));
    return {
      name: lineName,
      episodes: episodes
    };
  }).filter(line => line.episodes.length > 0);

  // Cache the last visited detail URL in persistent storage if needed by downstream logic
  storage.set("lastDetailUrl", ctx.url);

  return { lines };
}

function parseVideo(ctx) {
  const doc = html.parse(ctx.html, ctx.url);

  // Extract inline `var player_aaaa = {...}` script
  let playerConfig = null;
  for (const scriptEl of doc.select("script")) {
    const code = scriptEl.data();
    const match = code.match(/var\s+player_aaaa\s*=\s*(\{[\s\S]*?\})\s*(?:;|<\/|$)/);
    if (match) {
      playerConfig = JSON.parse(match[1]);
      break;
    }
  }

  if (!playerConfig || !playerConfig.url) {
    throw new Error("Unable to locate player configuration on play page.");
  }

  let rawStream = playerConfig.url;
  if (playerConfig.encrypt === 1) {
    rawStream = codec.urlDecode(rawStream);
  } else if (playerConfig.encrypt === 2) {
    rawStream = codec.urlDecode(atob(rawStream));
  }

  // If rawStream is already a direct .m3u8 / .mp4 URL, return it immediately
  if (/^https?:\/\/.+\.(m3u8|mp4)(\?|$)/i.test(rawStream)) {
    return {
      url: rawStream,
      headers: { Referer: ctx.url }
    };
  }

  // Otherwise resolve via the site's token API using a follow-up HTTP request
  const ts = String(Math.floor(Date.now() / 1000));
  const sign = codec.md5(`${rawStream}:${ts}:site_public_salt`);
  const resp = http.post("https://vod.example.com/api/parse_stream", {
    vid: rawStream,
    t: ts,
    sign: sign
  }, {
    headers: { Referer: ctx.url }
  });

  const data = resp.json();
  if (!data || !data.url) {
    throw new Error("Stream API did not return a valid playback URL.");
  }

  return {
    url: url.resolve(data.url, ctx.url),
    headers: {
      Referer: "https://vod.example.com/",
      "User-Agent": ctx.userAgent
    }
  };
}
```

---

### 6.3 Example C: Captcha / Cookie-Verified Source

Some sites gate their search endpoint behind a graphic captcha or anti-bot challenge (`requiresCookieVerification: true`).

`manifest.yaml` (excerpt):
```yaml
features:
  search:
    supportsNativeSearch: true
    requiresCookieVerification: true
    request:
      url: "https://protected.example.com/search"
      method: "GET"
      keywordParam: "q"
    cookieVerification:
      url: "https://protected.example.com/search?q=test"
  episodes:
    supportsNativeEpisodes: false
```

*(Notice `episodes.supportsNativeEpisodes: false`: this module parses search results natively in the app, and when the user taps an anime result, opens `detailUrl` directly in the in-app WebView for episode selection! Therefore `features.video` does not need to be declared.)*

`script.js`:
```javascript
function parseSearch(ctx) {
  // Check missing or expired cookies directly inside parseSearch (and similarly in parseEpisodes/parseVideo):
  if (!cookies.get("verify_pass") || ctx.status === 403 || ctx.html.includes("id=\"captcha-form\"")) {
    bgm.invalidateCookiesAndRequireVerification("需要完成安全验证后继续搜索");
  }

  const doc = html.parse(ctx.html, ctx.url);
  return doc.select("div.result-row > a").map(a => ({
    title: a.text().trim(),
    detailUrl: a.absUrl("href")
  }));
}
```

---

## 7. Signing, Update Verification & Packaging

When a user updates an installed module to a newer version, `SourceSignatureVerifier.verifyUpdate` checks:
1. **Identical `packageName`**: `candidate.packageName == installed.packageName`.
2. **Monotonic `versionCode`**: `candidate.versionCode > installed.versionCode`.
3. **Signature Pinning & Integrity**: The candidate must carry the **same signing identity** as the installed module and pass integrity verification.

Two signing modes are supported:

### Mode 1: Publisher Token Pinning (Simple)

Set a consistent identifier string in `manifest.yaml`:
```yaml
signature: "com.example.dev:key-fingerprint-2026"
```
Updates are accepted only if the new package has the exact same `signature` string.

### Mode 2: Ed25519 Cryptographic Package Signing (Recommended)

Provides cryptographic tamper detection across every file in the ZIP archive and prevents update hijacking even if `updateUrl` is compromised.

#### Step 1: Generate an Ed25519 Key Pair (Once)
Keep `private.pem` secret; embed the public key in `manifest.yaml`.

```bash
openssl genpkey -algorithm ED25519 -out private.pem
openssl pkey -in private.pem -pubout -outform DER | base64
```
*(Both 44-byte OpenSSL SPKI DER Base64 keys and 32-byte raw Ed25519 Base64/hex keys are accepted!)*

Put the Base64 public key into `manifest.yaml`:
```yaml
signature: "ed25519:MCowBQYDK2VwAyEA..."
```

#### Step 2: Compute Canonical Digest, Write `SIGNATURE`, and Build `.zip`

The canonical detached signing payload is constructed by sorting **all files inside the module directory except `SIGNATURE`** lexicographically by UTF-8 relative path, and concatenating:
```text
<relativePath>\t<lowercase_sha256_hex>\n
```

Save the following helper script as `pack_source.py` (requires `cryptography`, i.e. `pip install cryptography`):

```python
#!/usr/bin/env python3
import base64
import hashlib
import pathlib
import sys
import zipfile
from cryptography.hazmat.primitives.serialization import load_pem_private_key

def build_signed_package(module_dir: str, private_pem_path: str, output_zip: str) -> None:
    root = pathlib.Path(module_dir).resolve()
    priv_bytes = pathlib.Path(private_pem_path).read_bytes()
    private_key = load_pem_private_key(priv_bytes, password=None)

    files = {}
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        rel = path.relative_to(root).as_posix()
        if rel in ("SIGNATURE", ".DS_Store") or rel.startswith("__MACOSX/"):
            continue
        files[rel] = path.read_bytes()

    canonical_lines = []
    for rel in sorted(files.keys()):
        sha256_hex = hashlib.sha256(files[rel]).hexdigest()
        canonical_lines.append(f"{rel}\t{sha256_hex}\n")

    payload = "".join(canonical_lines).encode("utf-8")
    sig_b64 = base64.b64encode(private_key.sign(payload)).decode("ascii")
    (root / "SIGNATURE").write_text(sig_b64 + "\n", encoding="utf-8")
    files["SIGNATURE"] = (sig_b64 + "\n").encode("utf-8")

    with zipfile.ZipFile(output_zip, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for rel in sorted(files.keys()):
            zf.writestr(rel, files[rel])

    print(f"Packaged and signed {len(files)} files -> {output_zip}")

if __name__ == "__main__":
    build_signed_package(sys.argv[1], sys.argv[2], sys.argv[3])
```

Run:
```bash
python3 pack_source.py ./my-source ./private.pem ./my-source-v1.0.0.zip
```

If you are not using Ed25519 signing, package directly with standard `zip`:
```bash
cd my-source && zip -r ../my-source.zip manifest.yaml icon.png script.js -x "*.DS_Store"
```

### Remote Update Manifest (`updateUrl` YAML Specification)

When a module declares `updateUrl` in `manifest.yaml` (e.g. `https://example.com/modules/fullnative/update.yaml`), `BgmSourceModule`'s update checker (`SourceUpdateClient`) fetches that URL via HTTP `GET` and parses it as a UTF-8 YAML mapping:

```yaml
packageName: "com.example.fullnative"                  # Optional (if present, must match installed packageName)
versionName: "1.1.0"                                   # Required: human-readable version string
versionCode: 2                                         # Required: positive integer (> installed versionCode triggers update)
downloadUrl: "./releases/fullnative-v1.1.0.zip"        # Required: http(s) URL or relative path resolved against updateUrl
compatibleParserVersion: "^1.0.0"                      # Optional: SemVer range pre-checked before downloading the .zip
sha256: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" # Optional: 64-char hex SHA-256 of the .zip file
changelog: |-                                          # Optional: release notes shown in the update prompt
  - Fixed play page stream API signature
  - Added backup HD route parsing
```

#### Update Verification Flow
1. `SourceUpdateClient` fetches `updateUrl` and compares `remote.versionCode` against `installed.versionCode`.
2. If `remote.versionCode <= installed.versionCode`, the module is reported up to date.
3. If `compatibleParserVersion` is present and incompatible with the running `BgmSourceParser` version, the user is notified to update the app before downloading the module.
4. When the user confirms updating, the `.zip` is downloaded from `downloadUrl`:
   - If `sha256` is specified in `update.yaml`, the downloaded bytes must match that SHA-256 hex digest.
   - `SourceSignatureVerifier.verifyUpdate` verifies identical `packageName`, `candidate.versionCode > installed.versionCode`, pinned publisher signature / Ed25519 public key continuity, and full cryptographic package integrity.
   - Upon success, `SourceModuleStore` atomically upgrades the `.zip` and icon while **preserving** the user's `isEnabled` state, priority sort order, and all existing `storage` / `cookies` data.

---

## 8. Limits, Troubleshooting & Best Practices

| Resource / Constraint | Default Limit | Notes |
| --- | --- | --- |
| Follow-up HTTP requests per JS call | `25` | Exceeding throws `httpRequestLimitExceeded`. Batch or avoid per-item sub-requests in `parseSearch`. |
| Default HTTP timeout | `20s` | Configurable per call via `http.get(url, { timeout: 15 })`. |
| ZIP max file count | `512` | Keep packages lean (`manifest.yaml`, icon, scripts). |
| ZIP max single entry / total size | `16 MB` / `64 MB` | Uncompressed byte limits. |

### Common Pitfalls & Tips
1. **`el.absUrl("href")` returns `""`**: Make sure you passed `ctx.url` as the second parameter in `html.parse(ctx.html, ctx.url)`. Without a `baseUrl`, relative links like `"/play/1.html"` cannot be absolutized inside `html` (though returning relative `detailUrl` / `playPageUrl` / `url` from entry functions is still resolved automatically against `ctx.url` by the engine).
2. **Garbled Chinese/Japanese characters (Mojibake)**: The target website likely uses `GBK`/`GB18030` or `Shift_JIS` without declaring `charset=` in HTTP `Content-Type`. Add `encoding: "gbk"` (or `"shift_jis"`) to `request` / `episodes` / `video` in `manifest.yaml`, and `{ encoding: "gbk" }` in `http.get(...)`.
3. **Cookies pass in WebView but `403` in native requests**: Anti-bot systems (such as Cloudflare) bind cookies to the exact `User-Agent` string. Define a realistic browser `userAgent` at the top of `manifest.yaml` and do **not** override it with a different string in `http.get` headers — `SourceCookieVerificationViewController` automatically uses the manifest's `userAgent` for `WKWebView`.
4. **CDN `.m3u8` / `.mp4` fails to play with `403 Forbidden`**: Most video CDNs check the `Referer` (and sometimes `User-Agent` or `Origin`) header. Return `{ url: streamUrl, headers: { Referer: ctx.url, "User-Agent": ctx.userAgent } }` from `parseVideo(ctx)`.
