# 搜索源模块开发者编写指南

> For the English version of this guide, see: [SOURCE_MODULE_DEVELOPER_GUIDE.md](SOURCE_MODULE_DEVELOPER_GUIDE.md)

本文档面向 **番剧下载（BgmDownloader）** 搜索源模块开发者，详细说明如何基于 `BgmSourceParser`（当前解析器版本 `1.0.1`）设计、编写、签名、调试并打包一个 `.zip` 搜索源模块。

---

## 目录

1. [架构概览与三级能力模型](#1-架构概览与三级能力模型)
2. [ZIP 压缩包结构与打包规范](#2-zip-压缩包结构与打包规范)
3. [模块清单规范（`manifest.yaml`）](#3-模块清单规范manifestyaml)
   - [基本属性（12 项核心元数据）](#31-基本属性12-项核心元数据)
   - [兼容解析器版本范围语法](#32-兼容解析器版本范围语法)
   - [全局运行配置、WebView 脚本注入与扩展字段](#33-全局运行配置webview-脚本注入与扩展字段)
   - [基础功能 1：搜索功能（`features.search`）](#34-基础功能-1搜索功能featuressearch)
   - [基础功能 2：剧集列表解析功能（`features.episodes`）](#35-基础功能-2剧集列表解析功能featuresepisodes)
   - [基础功能 3：原生视频链接解析功能（`features.video`）](#36-基础功能-3原生视频链接解析功能featuresvideo)
   - [自定义扩展功能（`features.<custom>`）](#37-自定义扩展功能featurescustom)
   - [YAML 书写注意事项](#38-yaml-书写注意事项)
4. [JavaScript 入口函数与输入/输出契约](#4-javascript-入口函数与输入输出契约)
   - [函数声明与导出方式](#41-函数声明与导出方式)
   - [`parseSearch(ctx)` — 搜索结果解析](#42-parsesearchctx--搜索结果解析)
   - [`parseEpisodes(ctx)` — 播放线路/分组/剧集列表解析](#43-parseepisodesctx--播放线路分组剧集列表解析)
   - [`parseVideo(ctx)` — 原生播放视频流地址解析](#44-parsevideoctx--原生播放视频流地址解析)
5. [JavaScript 内置标准库 API 参考](#5-javascript-内置标准库-api-参考)
   - [`env` — 模块与运行环境元数据](#51-env--模块与运行环境元数据)
   - [`html` — SwiftSoup CSS 选择器 HTML DOM 解析](#52-html--swiftsoup-css-选择器-html-dom-解析)
   - [`http` — 后续 HTTP 请求客户端](#53-http--后续-http-请求客户端)
   - [`storage` — 模块内跨功能共享持久化键值存储](#54-storage--模块内跨功能共享持久化键值存储)
   - [`cookies` — 模块内跨功能共享持久化 Cookie 仓库](#55-cookies--模块内跨功能共享持久化-cookie-仓库)
   - [`codec` 与 `atob` / `btoa` — 编解码与哈希签名](#56-codec-与-atob--btoa--编解码与哈希签名)
   - [`url` — URL 解析与查询参数工具](#57-url--url-解析与查询参数工具)
   - [`require()` — ZIP 包内多文件模块化加载](#58-require--zip-包内多文件模块化加载)
   - [`bgm` — 解析器控制信号](#59-bgm--解析器控制信号)
   - [`console` — 调试日志输出](#510-console--调试日志输出)
   - [无头浏览器（WebView）支持（v1.0.1）](#511-无头浏览器webview支持v101)
6. [完整实战示例](#6-完整实战示例)
   - [示例 A：仅浏览器跳转的搜索源（无需编写 JS）](#61-示例-a仅浏览器跳转的搜索源无需编写-js)
   - [示例 B：完整三阶段原生解析源（多播放线路 + 二次加密 API 请求）](#62-示例-b完整三阶段原生解析源多播放线路--二次加密-api-请求)
   - [示例 C：需要验证码 / Cookie 人机验证的搜索源](#63-示例-c需要验证码--cookie-人机验证的搜索源)
7. [模块签名、更新校验与打包命令](#7-模块签名更新校验与打包命令)
8. [运行限制、常见问题排查与最佳实践](#8-运行限制常见问题排查与最佳实践)

---

## 1. 架构概览与三级能力模型

一个**搜索源模块**是一个标准的 `.zip` 压缩包，内部包含：
- **YAML 模块清单**（`manifest.yaml` 或 `manifest.yml`）：声明搜索源的基本属性、请求模板、Cookie 验证配置以及各阶段能力开关。
- **搜索源图标**（可选，如包内的 `icon.png` 或远程 URL）。
- **JavaScript 解析脚本**（如 `script.js` 及若干辅助 `.js` 文件）：运行在 iOS 原生 `JavaScriptCore` 沙箱中，内置 `SwiftSoup` 完整 CSS 选择器 DOM 解析器、支持后续发起任意 HTTP 请求的 `http` 客户端、常用加密/编解码工具以及专属持久化存储。

### 渐进式三级功能链路与应用内 WebView 回退

搜索源的三大基础功能呈渐进递进关系，在**任意一级**都可以选择“原生解析”或“退回应用内 WebView 加载”（未配置 `features.episodes`、`features.video` 或省略 `supportsNative...` 字段时，均默认视为 `false` 并自动退回应用内 WebView）：

```
第一级：搜索功能（features.search，所有模块必须配置 request）
  ├── supportsNativeSearch: false / 省略 ──► 退回应用内 WebView 加载搜索页（自动注入 webView.scripts）[流程结束]
  └── supportsNativeSearch: true         ──►（可选）检测 Cookie -> 无效时跳转 WebView 完成验证码并持久化 Cookie
                                         ──► 执行 JS `parseSearch(ctx)` ──► 返回 [{ title, detailUrl }]
                                                  │
                                                  ▼
第二级：剧集列表解析（features.episodes，可选；省略时默认退回应用内 WebView）
  ├── supportsNativeEpisodes: false / 省略 ─► 点击搜索结果直接进入应用内 WebView 加载 `detailUrl`（跳过空播放页，自动注入 webView.scripts）
  └── supportsNativeEpisodes: true        ─► 执行 JS `parseEpisodes(ctx)` ──► 返回 播放线路 / 剧集分组 / 剧集列表
                                                  │
                                                  ▼
第三级：原生视频链接解析（features.video，可选；省略时默认退回应用内 WebView）
  ├── supportsNativeVideo: false / 省略   ──► 点击选集后退回应用内 WebView 加载 `playPageUrl`（自动注入 webView.scripts）
  └── supportsNativeVideo: true          ──► 执行 JS `parseVideo(ctx)` ──► 返回可播放视频 URL（及可选请求头）
```

**清单校验规则：**
1. 所有搜索源模块**必须**配置 `features.search`（含 `request`）。
2. `features.episodes` 与 `features.video` 均为**可选**：省略或将对应 `supportsNative...` 设为 `false` 时，系统统一退回到应用内隔离 `WKWebView` 加载，并自动注入 `webView.scripts` 中配置的去广告、页面美化等 JS 脚本。

### 模块级跨功能共享持久化存储

系统为每一个搜索源（按 `packageName` 唯一区分）分配独立的本地 JSON 持久化存储空间：
- 在模块内**任何一个功能**（包括 `parseSearch`、`parseEpisodes`、`parseVideo`、自定义扩展功能、WebView 验证码提取出的 Cookie 以及 HTTP 响应头中的 `Set-Cookie`）写入的数据与 Cookie，**同一个模块内的所有其它功能均可实时读取与修改**。
- 不同 `packageName` 的搜索源模块之间完全隔离，无法读取或篡改其它源的存储和 Cookie。

---

## 2. ZIP 压缩包结构与打包规范

推荐的 `.zip` 包内文件结构如下：

```text
my-source.zip
├── manifest.yaml        # 必需：模块清单（或命名为 manifest.yml）
├── icon.png             # 可选：本地图标文件（由清单 icon 字段引用）
├── script.js            # 当启用任一原生解析或 Cookie 检测功能时必需
├── utils/               # 可选：原生解析多文件拆分脚本，通过 require('./utils/sign') 加载
│   └── sign.js
├── webview/             # 可选：退回应用内 WebView 时自动注入的独立去广告/页面美化脚本
│   ├── adblock.js
│   └── beautify.js
└── SIGNATURE            # 可选：Ed25519 独立签名文件（用于完整性与更新防篡改校验）
```

### 打包注意事项
- **根目录或单层文件夹均可**：推荐将 `manifest.yaml` 直接放在压缩包根目录。如果打包时连同外层单个文件夹一起压缩（例如 `my-source/manifest.yaml`），解析器也会自动识别该顶层目录作为模块根目录，并基于该目录解析 `icon`、`script`、`require(...)` 和 `SIGNATURE` 的相对路径。
- **压缩算法**：支持标准 ZIP 的 `Stored`（仅存储，方法 0）和 `Deflate`（标准压缩，方法 8）。不支持加密（带密码）的 ZIP 压缩包。
- **字符编码**：`manifest.yaml` 与所有 `.js` 脚本文件**必须**使用 UTF-8（无 BOM）编码保存。
- **路径安全**：严禁在压缩包中出现越过模块根目录的 `..`、前导 `/`、反斜杠 `\` 或空字符。macOS 压缩自动附带的 `__MACOSX/` 与 `.DS_Store` 会被解析器自动忽略。
- **体积与数量限制**：单个压缩包最多允许 `512` 个文件，单文件解压后不超过 `16 MB`，整包解压后总大小不超过 `64 MB`。

---

## 3. 模块清单规范（`manifest.yaml`）

### 3.1 基本属性（12 项核心元数据）

| 字段名 | 类型 | 是否必填 | 说明 | 示例 |
| --- | --- | --- | --- | --- |
| `name` | `String` | **必填** | 搜索源的名称（展示给用户）。 | `"示例番剧源"` |
| `icon` | `String` | 可选 | 搜索源的图标：填包内相对路径（推荐，如 `"icon.png"`）或 `http(s)://` 远程图片链接。 | `"icon.png"` |
| `packageName` | `String` | **必填** | 搜索源的包名（类似 Android 包名与 Apple Bundle ID）。必须采用反向域名格式并匹配正则 `^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_-]*)+$`。用于绑定持久化存储与校验更新身份。 | `"com.example.animesource"` |
| `versionName` | `String` | **必填** | 搜索源模块本身的版本号（供展示）。 | `"1.2.0"` |
| `versionCode` | `Int` | **必填** | 搜索源模块本身的版本代码（正整数 `>= 1`）。每次发布更新必须严格递增（更新校验要求 `新版本 > 旧版本`）。 | `3` |
| `compatibleParserVersion` | `String` | **必填** | 搜索源模块兼容的解析器版本范围（SemVer 范围表达式，当前解析器版本为 `1.0.1`）。 | `"^1.0.1"` |
| `description` | `String` | 可选 | 搜索源的介绍说明（默认空字符串 `""`）。 | `"支持高清多线路解析的番剧搜索源"` |
| `developer` | `String` | **必填** | 搜索源的开发者名称。 | `"Alice"` |
| `signature` | `String` 或 `Map` | 可选（强烈推荐） | 搜索源的签名信息（更新时校验发布者身份与包完整性）。支持 Ed25519 公钥签名（`"ed25519:<Base64公钥>"`）或固定签名令牌字符串，详见[第 7 节](#7-模块签名更新校验与打包命令)。 | `"ed25519:MCowBQ..."` |
| `updateUrl` | `String` (URL) | 可选 | 搜索源检测更新所使用的 `http(s)://` URL。 | `"https://example.com/source/update.yaml"` |
| `developerUrl` | `String` (URL) | 可选 | 搜索源开发者的官方网站链接。 | `"https://github.com/example"` |
| `homepageUrl` | `String` (URL) | 可选 | 搜索源本身的官方网站链接。 | `"https://anime.example.com"` |

### 3.2 兼容解析器版本范围语法

`compatibleParserVersion` 支持完整的语义化版本范围（SemVer Range）写法：

| 写法示例 | 含义 | 是否匹配当前 `1.0.0` |
| --- | --- | --- |
| `"^1.0.0"` | `>=1.0.0 <2.0.0`（兼容所有 1.x 次版本更新，**最推荐**） | 是 |
| `"~1.0.0"` | `>=1.0.0 <1.1.0`（仅兼容 1.0.x 补丁版本） | 是 |
| `">=1.0.0 <2.0.0"` | 显式上下界比较器组合（空格表示逻辑“与”） | 是 |
| `"1.0.0 - 1.5.0"` | 闭区间连字符范围（等价于 `>=1.0.0 <=1.5.0`） | 是 |
| `"1.x"` 或 `"1.*"` | 任意 `1.minor.patch` 版本 | 是 |
| `"*"` | 兼容任意解析器版本 | 是 |
| `"^1.0.0 \|\| ^2.0.0"` | 使用 `\|\|` 连接多个可兼容主版本区间（逻辑“或”） | 是 |

### 3.3 全局运行配置、WebView 脚本注入与扩展字段

| 字段名 | 类型 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `script` | `String` | `"script.js"` | 原生解析入口 JavaScript 脚本在压缩包内的相对路径。仅当启用了任一原生解析或 Cookie 检测功能时才要求存在。 |
| `userAgent` | `String` | 内置移动端 Safari UA | 模块全局默认 `User-Agent`。各功能节点（`search`、`episodes`、`video`）均可单独配置 `userAgent` 覆盖全局值。 |
| `webView` | `Map` | `{}` | 退回应用内 WebView 时的脚本注入配置（`webView.scripts`），用于按需拆分加载多个去广告、防弹窗、页面美化等独立 `.js` 文件。 |
| `extra` | `Map` | `{}` | 任意自定义扩展元数据（后续扩展属性可放置于此）。在 JS 脚本中可通过 `env.manifest.extra` 直接读取；顶层未知字段也会自动保留。 |

#### 应用内 WebView 脚本注入（`webView.scripts`）

当搜索、选集或视频播放任一阶段退回到应用内 `WKWebView` 时，系统会自动按顺序加载并注入 `webView.scripts` 中声明的 `.js` 文件：
- **多文件拆分规范**：去广告、页面美化等逻辑必须存放在压缩包内的一个或多个独立 `.js` 文件中（例如 `webview/adblock.js`、`webview/beautify.js`），**禁止**在 `manifest.yaml` 中直接内联 JS 代码，也**禁止**复用原生解析入口文件 `script.js`。
- **自动作用域隔离**：系统会自动将每个 `.js` 文件包裹在独立的 IIFE 作用域中执行，避免多个脚本文件之间的顶层 `const` / `let` 变量冲突。

```yaml
webView:
  scripts:
    - "webview/adblock-css.js"                  # 简写：默认 documentEnd 注入、仅主文档、全回退阶段生效
    - path: "webview/block-popups.js"           # 完整对象配置
      injectionTime: "documentStart"            # 注入时机："documentStart"（文档创建初）| "documentEnd"（DOM 加载完，默认）
      forMainFrameOnly: true                    # 默认 true；设为 false 可同时注入第三方播放器 <iframe>
      stages: ["search", "episodes", "video"]   # 可选：限定生效的回退阶段（省略则在所有 WebView 回退阶段生效）
      match:                                    # 可选：URL 通配符白名单（* 匹配任意字符；://*. 同时匹配根域名与子域名）
        - "*://*.example.com/*"
      exclude:                                  # 可选：URL 通配符排除列表
        - "*://*.example.com/login*"
```

### 3.4 基础功能 1：搜索功能（`features.search`）

**所有搜索源模块都必须配置 `features.search`。**

```yaml
features:
  search:
    supportsNativeSearch: true            # 属性1：是否适配了原生搜索解析功能（必填）
    requiresCookieVerification: false     # 属性2：原生搜索是否需要 Cookie 验证（默认 false）
    userAgent: "Mozilla/5.0 ..."          # 可选：覆盖全局 userAgent
    skipInitialFetch: false               # 可选：默认 false（由解析器先按 request 抓取页面再交给 JS）
    function: "parseSearch"               # 可选：JS 入口函数名，默认 "parseSearch"
    failureMessageFunction: "formatSearchFailure" # 可选：自定义搜索失败提示文案的 JS 钩子函数名
    messages:                             # 可选：按场景静态覆盖搜索失败/空结果/验证提示文案（未配置则走应用默认文案）
      empty: "未找到番剧，建议仅输入主标题后重试。"
      cookieVerification: "该站点触发了人机验证，点击此处完成验证。"
      cookieVerificationRetry: "验证状态尚未生效，请点击重新验证。"
      error: "站点暂时无法访问，请稍后重试。"
    request:
      url: "https://anime.example.com/search"
      method: "GET"                       # "GET" 或 "POST"（默认 "GET"）
      keywordParam: "wd"                  # 搜索关键词参数名（也可直接在 url 或 bodyTemplate 中写 {keyword}）
      extraParams:                        # 可选：附加的固定查询参数或表单参数
        type: "anime"
      bodyEncoding: "form"                # POST 请求体编码："form"（默认）| "json" | "raw"
      bodyTemplate: null                  # 可选：当 bodyEncoding 为 "json" 或 "raw" 时的自定义模板
      headers:                            # 可选：附加 HTTP 请求头
        Referer: "https://anime.example.com/"
      encoding: "utf-8"                   # 可选：响应字符集（如 "utf-8"、"gbk"、"gb18030"、"big5"、"shift_jis"、"euc-jp"）
    cookieVerification:                   # 当 requiresCookieVerification 为 true 时必填
      url: "https://anime.example.com/verify"
```

#### `features.search` 详细行为说明
1. **未适配原生搜索解析（`supportsNativeSearch: false`）**：
   - 解析器不会运行 JS，而是根据 `request`（目标 `url`、`GET`/`POST`、`keywordParam`、`extraParams` 等）构建完整的 `SourceBrowserNavigationAction`，供上层在应用内 WebView 中加载搜索页。
   - 若 `method: "POST"` 且 `bodyEncoding: "form"`，解析器除生成 `URLRequest` 外，还提供自动提交的 HTML `<form>` 表单，方便内置浏览器视图直接跳转 POST 搜索页。
2. **适配原生搜索且需要 Cookie 验证（`supportsNativeSearch: true` 且 `requiresCookieVerification: true`）**：
   - 必须提供 `cookieVerification.url`（验证页链接）。
   - 解析器不再提供独立的前置 Cookie 校验函数；由 `parseSearch`（以及 `parseEpisodes`、`parseVideo`）自行通过 `cookies.get(...)`、`ctx.status` 或 `ctx.html` 判断 Cookie 是否缺失或过期，并调用 `bgm.requireCookieVerification(reason?)` 或 `bgm.invalidateCookiesAndRequireVerification(reason?)` 触发验证。
   - 系统弹出内置 `WKWebView`（`SourceCookieVerificationViewController`，自动使用该搜索源配置的 `User-Agent` 与独立无痕数据存储）；用户完成验证后手动点击“完成验证”，系统保存 Cookie 到持久化存储并重试当前步骤。
3. **适配原生搜索解析（`supportsNativeSearch: true`）**：
   - 引擎自动携带 `User-Agent`、自定义 `headers` 及该源已持久化的 Cookie 请求 `request`（若脚本希望完全自行构造请求，可设 `skipInitialFetch: true`），随后将响应 HTML 与上下文传入 `parseSearch(ctx)`。
   - **关键词注入方式**：既可以通过 `keywordParam: "wd"` 自动拼接查询参数/表单字段，也可以在 `request.url`（如 `"https://example.com/s/{keyword}.html"`）或 `bodyTemplate` 中使用占位符 `{keyword}`（自动做 URL 或 JSON 转义）或 `{rawKeyword}`（原始字符串）。
4. **可选自定义搜索失败提示文案（`messages` / 动态返回 / `formatSearchFailure`）**：
   - 模块完全可以不配置此能力；未配置或返回 `null`/`""` 时自动使用应用内置默认文案。
   - **优先级**：JS 动态文案（`bgm.failSearch(message)`、`parseSearch` 返回 `{ items: [], message }` 或 `{ message }`、`bgm.requireCookieVerification(reason)`）> 可选 JS 钩子 `formatSearchFailure(ctx)`（参数 `{ reason, keyword, errorCode, errorMessage, defaultMessage }`，其中 `reason` 为 `"empty"` / `"cookieVerification"` / `"cookieVerificationRetry"` / `"error"`）> `manifest.yaml` 中 `features.search.messages.<reason>` > 应用默认文案。

### 3.5 基础功能 2：剧集列表解析功能（`features.episodes`）

**可选配置。** 当省略 `features.episodes` 或 `supportsNativeEpisodes: false` 时，用户点击原生搜索结果会直接进入应用内 WebView 加载 `detailUrl`（跳过空白原生播放页），并自动注入 `webView.scripts`。

```yaml
  episodes:
    supportsNativeEpisodes: true          # 属性1：是否适配了原生剧集列表解析功能（必填）
    userAgent: "Mozilla/5.0 ..."          # 可选：覆盖全局 userAgent
    headers:
      Referer: "https://anime.example.com/"
    encoding: "utf-8"                     # 可选：网页字符编码
    skipInitialFetch: false               # 可选：默认 false
    function: "parseEpisodes"             # 可选：JS 入口函数名，默认 "parseEpisodes"
```

- 当 `supportsNativeEpisodes: false` 时：直接返回上一轮解析出的条目 `detailUrl`，供系统跳转浏览器选集。
- 当 `supportsNativeEpisodes: true` 时：引擎携带 `User-Agent`、`headers` 和模块共享持久化 Cookie 请求 `detailUrl`，并将网页源码交给 `parseEpisodes(ctx)`（同样支持脚本内继续发起后续 HTTP 请求）。

### 3.6 基础功能 3：原生视频链接解析功能（`features.video`）

**可选配置。** 当省略 `features.video` 或 `supportsNativeVideo: false` 时，用户点击剧集后会退回应用内 WebView 加载 `playPageUrl`，并自动注入 `webView.scripts`。

```yaml
  video:
    supportsNativeVideo: true             # 属性1：是否适配了原生视频链接解析功能（必填）
    userAgent: "Mozilla/5.0 ..."          # 可选：覆盖全局 userAgent
    headers:
      Referer: "https://anime.example.com/"
    encoding: "utf-8"                     # 可选：网页字符编码
    skipInitialFetch: false               # 可选：默认 false
    function: "parseVideo"                # 可选：JS 入口函数名，默认 "parseVideo"
```

- 当 `supportsNativeVideo: false` 时：直接返回上一轮解析出的播放页 `playPageUrl`，供系统跳转浏览器观看。
- 当 `supportsNativeVideo: true` 时：引擎携带 `User-Agent`、`headers` 和模块共享持久化 Cookie 请求 `playPageUrl`，并将源码交给 `parseVideo(ctx)`（支持脚本继续发起二次 API 请求解密直链），最终提取出可播放的视频流 URL。

### 3.7 自定义扩展功能（`features.<custom>`）

为了便于后续功能扩展，`features:` 下除 `search`、`episodes`、`video` 之外的任意自定义子节点都会被自动注册为扩展功能：

```yaml
  danmaku:
    function: "fetchDanmaku"
    userAgent: "CustomUA/1.0"
```

上层可通过 `session.executeExtension(featureName: "danmaku", input: ...)` 调用，且同样共享该模块的 `storage`、`cookies`、`http` 与 `html` 运行环境。

### 3.8 YAML 书写注意事项

- **缩进只能使用空格，严禁使用 Tab（`\t`）**（推荐统一 2 空格缩进）。
- 包含特殊前缀符号（如 `^`、`~`、`*`、`>=`、`{`、`[`）的字符串建议加上双引号，例如 `compatibleParserVersion: "^1.0.0"`。
- `#` 只有在行首或前面有空白字符时才会被识别为注释，因此未加引号的 URL 锚点（如 `https://example.com/index#top`）不会被误截断。
- 多行介绍文案可使用 `|-`（保留换行且去除末尾空行）或 `>-`（折叠多行为单段文本）。

---

## 4. JavaScript 入口函数与输入/输出契约

### 4.1 函数声明与导出方式

你可以在 `script.js` 中直接定义**顶层全局函数**：

```javascript
function parseSearch(ctx) { /* ... */ }
function parseEpisodes(ctx) { /* ... */ }
function parseVideo(ctx) { /* ... */ }
```

也可以使用 **CommonJS `module.exports` / `exports`** 导出：

```javascript
module.exports = {
  parseSearch,
  parseEpisodes,
  parseVideo
};
```

---

### 4.2 `parseSearch(ctx)` — 搜索结果解析

将搜索页 HTML 或 JSON API 响应解析为最基本的条目列表（**仅需解析条目标题与条目详细链接，无需解析封面或其它附加数据**）。

#### 传入参数 `ctx`
```javascript
{
  keyword: "葬送的芙莉莲",
  url: "https://anime.example.com/search?wd=%E8%91%AC...", // 重定向后的最终 URL
  status: 200,                                              // 若 skipInitialFetch: true 则为 0
  headers: { "Content-Type": "text/html; charset=utf-8" },
  html: "<!doctype html>...",                               // 解码后的网页源码（或 JSON 文本）
  userAgent: "Mozilla/5.0 ...",
  request: {
    url: "https://anime.example.com/search?wd=...",
    method: "GET",
    headers: { "User-Agent": "Mozilla/5.0 ..." },
    parameters: { wd: "葬送的芙莉莲" }
  }
}
```

#### 返回值格式
返回对象数组（或 `{ items: [...] }`），每个对象包含：
- `title`（`String`，**必填**，非空）：番剧条目的标题。
- `detailUrl`（`String`，**必填**；也兼容别名 `detailURL` 或 `url`）：条目的详情页链接。支持返回相对路径（如 `"/bangumi/1024.html"`），解析器会自动基于 `ctx.url` 补全为完整绝对 URL。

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

### 4.3 `parseEpisodes(ctx)` — 播放线路/分组/剧集列表解析

接收上一阶段解析出的 `detailUrl` 及其页面源码，解析播放线路（如有）、剧集分组（如有）、详细的剧集列表和对应的播放页链接。

#### 传入参数 `ctx`
```javascript
{
  detailUrl: "https://anime.example.com/bangumi/1024.html", // 上一轮传入的条目详细链接
  url: "https://anime.example.com/bangumi/1024.html",       // 最终响应 URL
  status: 200,
  headers: { ... },
  html: "<!doctype html>...",
  userAgent: "Mozilla/5.0 ..."
}
```

#### 四种灵活的返回值格式（解析器自动归一化）

不同番剧网站的结构差异很大，你可以根据网站实际情况返回以下**任意一种**结构，引擎会自动将其统一转换为标准的 `SourceEpisodeCatalog`：

1. **同时包含“播放线路”与“剧集分组”**（完整层级）：
   ```javascript
   return {
     lines: [
       {
         name: "高清主线路",
         groups: [
           {
             name: "TV正片",
             episodes: [
               { title: "第01话", playPageUrl: "/play/1024-1-1.html" },
               { title: "第02话", playPageUrl: "/play/1024-1-2.html" }
             ]
           },
           {
             name: "SP/OVA",
             episodes: [
               { title: "OVA 1", playPageUrl: "/play/1024-1-ova1.html" }
             ]
           }
         ]
       }
     ]
   };
   ```

2. **包含“播放线路”，无子分组**（最常见的多线路番剧站结构）：
   ```javascript
   return {
     lines: [
       {
         name: "线路一",
         episodes: [
           { title: "第01话", playPageUrl: "/play/1024-1-1.html" }
         ]
       },
       {
         name: "备用线路",
         episodes: [
           { title: "第01话", playPageUrl: "/play/1024-2-1.html" }
         ]
       }
     ]
   };
   ```

3. **无播放线路，仅包含“剧集分组”**：
   ```javascript
   return {
     groups: [
       {
         name: "本篇",
         episodes: [{ title: "第01话", playPageUrl: "/play/1024-1.html" }]
       }
     ]
   };
   ```

4. **既无播放线路也无分组（直接返回扁平剧集数组）**：
   ```javascript
   return [
     { title: "第01话", playPageUrl: "/play/1024-1.html" },
     { title: "第02话", playPageUrl: "/play/1024-2.html" }
   ];
   // 注：返回 `{ episodes: [...] }` 也完全等价。
   ```

*（单集对象字段别名兼容：标题支持 `title` 或 `name`；播放页链接支持 `playPageUrl`、`playPageURL` 或 `url`。）*

---

### 4.4 `parseVideo(ctx)` — 原生播放视频流地址解析

接收上一阶段解析出的 `playPageUrl` 及其源码，提取可直接播放的视频 URL（如 `.m3u8`、`.mp4` 等）。

#### 传入参数 `ctx`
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

#### 返回值格式

支持以下两种返回形式：
- **直接返回视频 URL 字符串**：
  ```javascript
  return "https://cdn.example.com/videos/1024/ep01/index.m3u8";
  ```
- **返回包含 `url` 与可选播放请求头 `headers` 的对象**（当视频 CDN 校验防盗链 `Referer` 或 `User-Agent` 时强烈推荐）：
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

## 5. JavaScript 内置标准库 API 参考

脚本运行在 Apple 原生 `JavaScriptCore` 引擎上，完整支持现代 ES6+ 语法（`const`/`let`、箭头函数、模板字符串、解构赋值、`RegExp`、`JSON`、`Map`/`Set` 等）。请注意沙箱并非浏览器网页环境，没有 `window` 或 `XMLHttpRequest`，请使用引擎注入的以下原生全局对象：

### 5.1 `env` — 模块与运行环境元数据

只读冻结对象，包含当前模块及解析器版本信息：

```javascript
env.packageName    // "com.example.animesource"
env.sourceName     // "示例番剧源"
env.versionName    // "1.2.0"
env.versionCode    // 3
env.parserVersion  // "1.0.1"
env.userAgent      // 当前执行功能实际生效的 User-Agent
env.manifest       // 完整的 manifest.yaml 解析对象（可通过 env.manifest.extra 读取自定义扩展字段）
```

---

### 5.2 `html` — SwiftSoup CSS 选择器 HTML DOM 解析

底层由原生 `SwiftSoup` 驱动，支持完整 CSS 选择器查询且无内存泄漏。

#### 解析入口
- `html.parse(rawHtml, baseUrl = "")` → `Element`（解析完整 HTML 文档）
- `html.parseFragment(rawHtml, baseUrl = "")` → `Element`（解析 HTML 局部片段）

> **重要提示**：调用 `html.parse(ctx.html, ctx.url)` 时请务必把 `ctx.url` 作为第二个参数传入，这样调用 `el.absUrl("href")` 或 `el.absUrl("src")` 时才能自动将相对路径拼接为完整绝对 URL！

#### `Element` 节点方法一览

| 方法 | 返回类型 | 说明 |
| --- | --- | --- |
| `el.select(cssSelector)` | `Array<Element>` | 使用 CSS 选择器查找所有匹配后代节点，返回原生 JS 数组（可直接链式调用 `.map`、`.filter`、`.find`）。 |
| `el.selectFirst(cssSelector)` | `Element \| null` | 查找第一个匹配节点；未找到时返回 `null`。 |
| `el.text()` | `String` | 获取当前元素及其所有子孙元素的合并纯文本。 |
| `el.ownText()` | `String` | 仅获取当前元素自身直接持有的文本（不含子标签内文本）。 |
| `el.html()` | `String` | 获取内部 HTML 字符串（innerHTML）。 |
| `el.outerHtml()` | `String` | 获取包含自身标签在内的完整外部 HTML 字符串（outerHTML）。 |
| `el.data()` | `String` | 获取 `<script>` 或 `<style>` 标签内部的原始脚本文本（不做 HTML 实体转义，提取播放器内联 JS 变量时极其实用）。 |
| `el.attr(name)` | `String` | 获取属性值；属性不存在时返回空字符串 `""`。 |
| `el.hasAttr(name)` | `Boolean` | 判断属性是否存在。 |
| `el.absUrl(attrName = "href")` | `String` | 基于 `baseUrl` 将指定属性（默认 `"href"`）解析为绝对 URL（兼容 `//cdn...` 协议相对链接及含中文未编码路径）。 |
| `el.tagName()` | `String` | 获取标签名（如 `"a"`、`"div"`）。 |
| `el.id()` | `String` | 获取元素 `id` 属性（无则返回 `""`）。 |
| `el.hasClass(className)` | `Boolean` | 判断是否包含指定 CSS 类名。 |
| `el.parent()` | `Element \| null` | 获取父元素节点。 |
| `el.children()` | `Array<Element>` | 获取所有直接子元素节点数组。 |
| `el.nextSibling()` | `Element \| null` | 获取下一个相邻兄弟元素节点。 |
| `el.prevSibling()` | `Element \| null` | 获取上一个相邻兄弟元素节点。 |

#### 常用 CSS 选择器速查
- 标签 / ID / 类名：`div`、`#player`、`.episode-list`、`a.item`
- 层级组合：`ul.list > li`（直接子节点）、`div.box a`（后代节点）、`h2 + ul`（紧邻兄弟）、`h2 ~ div`（后续兄弟）
- 属性匹配：`a[href]`、`a[href^="/play/"]`（前缀）、`a[href$=".html"]`（后缀）、`div[data-url*="m3u8"]`（包含）
- 伪类选择器：`li:first-child`、`li:last-child`、`li:nth-child(2)`、`div:has(a.ep)`、`a:not(.disabled)`、`span:contains(正片)`

---

### 5.3 `http` — 后续 HTTP 请求客户端

所有 JS 函数（`parseSearch`、`parseEpisodes`、`parseVideo` 及扩展函数）均可在后台工作线程中直接同步发起后续 HTTP 请求（无需繁琐的 `await` 回调地狱）。

- `http.get(url, options?)` → `HttpResponse`
- `http.post(url, body?, options?)` → `HttpResponse`
- `http.request(options)` → `HttpResponse`

#### 请求配置项 `options`

```javascript
const resp = http.request({
  url: "https://anime.example.com/api/v1/video",
  method: "POST",                   // 默认 "GET"，支持 "POST"、"PUT"、"HEAD" 等
  params: { t: Date.now() },        // 自动编码并追加到 URL 查询字符串
  headers: {
    Referer: "https://anime.example.com/",
    "X-Requested-With": "XMLHttpRequest"
  },
  // POST/PUT 请求体可任选以下一种便捷方式：
  form: { id: "1024", line: "1" },  // 自动编码为 application/x-www-form-urlencoded
  // json: { id: 1024 },            // 自动序列化并设置 application/json; charset=utf-8
  // body: "原始文本请求体",          // 原始 UTF-8 字符串请求体
  // bodyBase64: "...",             // 二进制请求体（Base64 编码）
  encoding: "utf-8",                // 可选：强制指定响应解码字符集（如 "gbk"、"shift_jis"）
  timeout: 20,                      // 超时时间（秒，默认 20）
  followRedirects: true,            // 是否自动跟随 3xx 重定向（默认 true；若需读取 Location 头可设为 false）
  includeCookies: true,             // 是否自动附带该源持久化存储中的 Cookie（默认 true）
  saveCookies: true                 // 是否自动将响应 Set-Cookie 写入该源持久化存储（默认 true）
});
```

> 提示：调用简写 `http.post(url, body, options)` 时，若第二个参数 `body` 传入普通 JS 对象，默认按 `form`（表单 `application/x-www-form-urlencoded`）发送；若需发送 JSON，请使用 `http.post(url, null, { json: { id: 1024 } })`。

#### `HttpResponse` 响应对象属性与方法

| 属性 / 方法 | 类型 | 说明 |
| --- | --- | --- |
| `resp.status` | `Number` | HTTP 状态码（如 `200`、`302`、`403`）。 |
| `resp.ok` | `Boolean` | 当 `200 <= status < 300` 时为 `true`。 |
| `resp.url` | `String` | 最终响应的 URL（若跟随了重定向则为落地 URL）。 |
| `resp.headers` | `Object` | 响应头键值对字典。 |
| `resp.header(name)` | `String \| null` | 不区分大小写读取响应头（例如 `resp.header("location")`）。 |
| `resp.body` | `String` | 解码后的响应文本内容。 |
| `resp.bodyBase64` | `String` | 原始响应字节流的 Base64 字符串。 |
| `resp.json()` | `Any` | 将 `resp.body` 解析为 JSON 对象/数组。 |
| `resp.dom()` | `Element` | `html.parse(resp.body, resp.url)` 的快捷方法。 |

---

### 5.4 `storage` — 模块内跨功能共享持久化键值存储

按 `packageName` 独立落盘保存，支持存储任意可 JSON 序列化的数据（字符串、数字、布尔值、数组、嵌套对象）。模块内任一功能写入的数据，其它功能均可立即读取。

```javascript
storage.set("apiToken", { token: "abc", expiresAt: Date.now() + 3600_000 });
const cached = storage.get("apiToken", null); // 第二个参数为键不存在时的默认返回值（默认 null）
const exists = storage.has("apiToken");       // true
const allKeys = storage.keys();               // ["apiToken"]
const snapshot = storage.getAll();            // { apiToken: { ... } }
storage.remove("apiToken");                   // 删除指定键（调用 storage.set(key, null) 效果相同）
storage.clear();                              // 清空所有键值项（不会清空 cookies）
```

---

### 5.5 `cookies` — 模块内跨功能共享持久化 Cookie 仓库

与 WebView 人机验证提取的 Cookie 以及 `http` 客户端自动收发的 Cookie 实时互通。

```javascript
const clearance = cookies.get("cf_clearance");                       // 可选第 2 参数：targetUrl
const allMap = cookies.getAll("https://anime.example.com");          // { cf_clearance: "...", ... }
const headerStr = cookies.getHeader("https://anime.example.com");    // "cf_clearance=...; sid=..."

cookies.set("age_verified", "1", {
  domain: "anime.example.com",
  path: "/",
  secure: true
});

cookies.remove("age_verified", "anime.example.com");
cookies.clear();
```

---

### 5.6 `codec` 与 `atob` / `btoa` — 编解码与哈希签名

由 iOS 原生 `CryptoKit` 提供支持，方便解密常见播放器加密参数或计算接口签名：

| 函数 | 说明 |
| --- | --- |
| `btoa(str)` / `codec.base64Encode(str)` | UTF-8 字符串 → 标准 Base64 编码字符串。 |
| `atob(b64)` / `codec.base64Decode(b64)` | 标准或 URL-Safe Base64 字符串 → UTF-8 明文字符串。 |
| `codec.hexEncode(str)` | UTF-8 字符串 → 小写十六进制（Hex）字符串。 |
| `codec.hexDecode(hex)` | 十六进制字符串 → UTF-8 明文字符串。 |
| `codec.urlEncode(str)` | URL 查询参数组件百分号编码（遵循 RFC 3986）。 |
| `codec.urlDecode(str)` | URL 百分号解码（自动处理 `+` 与 `%XX`）。 |
| `codec.md5(str)` | 计算 UTF-8 字符串的 32 位小写十六进制 MD5 摘要。 |
| `codec.sha1(str)` | 计算 UTF-8 字符串的 40 位小写十六进制 SHA-1 摘要。 |
| `codec.sha256(str)` | 计算 UTF-8 字符串的 64 位小写十六进制 SHA-256 摘要。 |
| `codec.hmacSha256(message, secret)` | 计算 64 位小写十六进制 HMAC-SHA256 消息认证码。 |

---

### 5.7 `url` — URL 解析与查询参数工具

```javascript
url.resolve("../play/1.html", "https://anime.example.com/vod/10.html");
// -> "https://anime.example.com/play/1.html"

url.parseQuery("https://anime.example.com/watch?id=10&ep=2#player");
// -> { id: "10", ep: "2" }

url.buildQuery({ id: 10, q: "芙莉莲" });
// -> "id=10&q=%E8%8A%99%E8%8E%89%E8%8E%B2"
```

---

### 5.8 `require()` — ZIP 包内多文件模块化加载

当搜索源逻辑较复杂时，可将公共加解密或工具代码拆分到压缩包内的多个 `.js` 文件中，通过 CommonJS `require()` 按相对路径引用（带自动缓存）：

```javascript
// utils/playerHelper.js
exports.extractPlayerJSON = function(scriptCode) {
  const match = scriptCode.match(/var\s+player_aaaa\s*=\s*(\{[\s\S]*?\})\s*;/);
  return match ? JSON.parse(match[1]) : null;
};

// script.js
const { extractPlayerJSON } = require("./utils/playerHelper"); // `.js` 后缀可省略
```

---

### 5.9 `bgm` — 解析器控制信号

- `bgm.manifest`：等价于 `env.manifest`。
- `bgm.stage`：当前原生解析阶段（`"search"`、`"episodes"`、`"video"`，在自定义扩展功能中为 `null`）。
- `bgm.headless`：只读对象，提供 `stages`（`{ SEARCH, EPISODES, VIDEO }`）、`contracts`（各阶段标准回传契约）及 `contractFor(stage)`。
- `bgm.requestHeadlessWebView(options)`：在三个原生解析入口（搜索/剧集/视频链接）中申请调用无头浏览器（详见[第 5.11 节](#511-无头浏览器webview支持v101)）。
- `bgm.requireCookieVerification(reason?)`：立即中止当前脚本执行，并通知上层弹出 WebView 进行 Cookie 验证（需在 `manifest.yaml` 中配置 `features.search.cookieVerification`）。
- `bgm.invalidateCookiesAndRequireVerification(reason?)`：立即清空当前已失效的持久化 Cookie 并请求弹出 WebView 重新验证。适用于使用中途遭遇网站 WAF 拦截或验证码过期的场景。
- `bgm.failSearch(message)`：立即中止 `parseSearch` 执行，并将 `message` 直接作为搜索失败提示展示给用户（不暴露原始 JS 异常堆栈）。

---

### 5.10 `console` — 调试日志输出

```javascript
console.log("解析到条目数:", items.length);
console.debug("响应信息:", { status: ctx.status, url: ctx.url });
console.info("命中接口节点:", apiHost);
console.warn("主选择器未命中，启用备用选择器");
console.error("播放器配置异常:", rawText);
```

这些方法支持多个参数，可在入口脚本、解析函数和通过 `require()` 加载的辅助脚本中使用。对象和数组会序列化为 JSON，循环引用显示为 `[Circular]`，`Error` 对象会在可用时附带调用堆栈，`undefined` 会保留为文字 `undefined`。

日志会自动写入应用日志存储。触发搜索源功能后，进入 **设置 → 查看日志**，选择模块 **BgmSourceParser**，再搜索源的 `packageName` 或日志内容。每条日志带有 `[packageName][JS][functionName]` 前缀，其中 `functionName` 表示当前解析器调用的函数，脚本加载期间打印的日志也使用这一标记。`console.log/debug` 对应 **v**，`info` 对应 **i**，`warn` 对应 **w**，`error` 对应 **e**；选择 **全部** 可以看到所有级别。点击日志可查看包含多行堆栈的完整内容，也可以通过分享按钮导出日志。日志遵循设置中的保留时长。

宿主无需额外配置。若提供 `SourceJSRuntimeConfiguration.onConsoleLog`，回调还会收到原始方法名（`log`、`debug`、`info`、`warn` 或 `error`）和不带宿主前缀的格式化消息。脚本加载或函数执行中的未捕获异常也会以错误级别记录，并在可用时附带脚本来源、行号和调用堆栈；这些运行时异常不会触发 console 回调。

日志页展示打开时的快照。打印新日志后，请返回设置并重新打开“查看日志”，以加载最新记录。

---

### 5.11 无头浏览器（WebView）支持（v1.0.1）

**三个原生解析入口**（`parseSearch`、`parseEpisodes`、`parseVideo`）均可调用 `bgm.requestHeadlessWebView(options)` 申请启动无头浏览器（离屏 `WKWebView`）。在自定义扩展功能中调用或传入与当前入口不匹配的 `stage` 会直接报错。

#### 首次调用用户授权机制（按模块持久化）
- 模块**首次**申请调用无头浏览器时，弹出系统提示框（展示模块名称：“`<sourceName>`”想使用“浏览器”）。
- **允许**：按 `packageName` 持久化保存，后续不再重复询问。
- **拒绝**：按 `packageName` 持久化保存，此后永久禁止使用无头浏览器，不再重复询问。
- 在搜索源详情页执行“清空持久化数据与 Cookie”或卸载模块会重置授权记录；JS 内的 `storage.clear()` / `cookies.clear()` **无法**清除或篡改授权决定。

#### 调用参数（`bgm.requestHeadlessWebView(options)`）

| 字段 | 类型 | 是否必填 | 说明 |
| --- | --- | --- | --- |
| `stage` | `String` | **必填** | 触发时机，必须等于 `bgm.stage`（`"search"` / `"episodes"` / `"video"`）。 |
| `script` | `String` | 与 `scriptPath` 二选一 | 交由无头浏览器执行的内联 JavaScript 脚本内容。 |
| `scriptPath` | `String` | 与 `script` 二选一 | ZIP 包内的 `.js` 相对路径（优先相对入口脚本目录查找，再相对包根目录查找）。 |
| `contract` | `Object` | 建议传入 | 解析器暴露的回传接口契约（可通过 `bgm.headless.contractFor(stage)` 获取，传入时会校验 `stage` 与 `resultType`）。 |
| `url` | `String` | 可选 | 自定义加载目标 `http(s)` URL（默认继承当前阶段请求 URL）。 |
| `method` / `headers` / `body` | 多种 | 可选 | 可选覆盖当前阶段默认请求的 HTTP 方法、请求头或请求体。 |
| `html` | `String` | 可选 | 可选直接加载 HTML 字符串（以 `url` 为 baseURL）。 |
| `userAgent` | `String` | 可选 | 覆盖无头浏览器 `User-Agent`。 |
| `injectionTime` | `String` | 可选 | `"documentStart"` 或 `"documentEnd"`（默认）。 |
| `forMainFrameOnly` | `Boolean` | 可选 | 默认 **`false`**，确保脚本同时注入主页面与嵌套 `<iframe>` 等子框架。 |
| `timeout` | `Number` | 可选 | 超时秒数（默认 `30`，限制范围 `1...120`）。 |
| `args` | `Any` | 可选 | 可 JSON 序列化的自定义参数，在 WebView 内通过 `window.__bgmParser.args` 读取。 |
| `onDenied` | `Function` | 可选 | 未获得审批（拒绝或无可用界面弹窗）时同步触发的回调。 |

#### 执行控制流程
- **审批通过**：启动隔离的非持久化 `WKWebView`（自动注入模块 `SourcePersistentStore` 中的 Cookie，结束时自动回写），同时**立即停止原 JavaScript 执行**（即使原 JS 用 `try/catch` 包裹，后续语句与副作用桥接也会被拦截）。
- **审批未通过**：不启动无头浏览器，立即调用 `options.onDenied(result)`（如有）并返回 `{ approved: false, status: "denied" | "unavailable", stage }`，由原 JavaScript 继续走原有回退逻辑。

#### 解析器暴露给无头浏览器的回传接口（`window.__bgmParser`）
在 `documentStart` 阶段自动注入主文档及**所有嵌套 `<iframe>`**（若 `window.bgmParser` 未定义也会同步挂载别名）：
- `window.__bgmParser.version`（`"1.0.1"`）、`stage`、`isMainFrame`、`frameUrl`、`args`、`contract`
- `window.__bgmParser.resolve(result)` — 通用结果回传（按当前阶段契约解码）。
- `window.__bgmParser.resolveSearch(result)` — `SearchResult`：`[{ title, detailUrl }]`、`{ items: [...], message? }` 或 `{ message }`。
- `window.__bgmParser.resolveEpisodes(result)` — `EpisodeCatalog`：`{ lines }`、`{ groups }`、`{ episodes }` 或 `[{ title, playPageUrl }]`。
- `window.__bgmParser.resolveVideo(result)` — `VideoStream`：URL 字符串或 `{ url, headers? }`。
- `window.__bgmParser.reject(errorOrMessage)` — 主动报错并中止本次无头浏览器执行。
- `window.__bgmParser.failSearch(message)` — 搜索阶段上报用户可读的失败提示。
- `window.__bgmParser.requireCookieVerification(reason?)` / `invalidateCookiesAndRequireVerification(reason?)`。
- `window.__bgmParser.log(level, ...args)`（并自动转发 `console.*` 到应用日志）。
- `window.__bgmParser.broadcastToFrames(data)` / `onFrameMessage(callback)` — 跨 `iframe` 的 `postMessage` 广播与监听辅助方法。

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

  // 仅在用户拒绝授权（或无法弹窗授权）时才会执行到这里：
  if (!res.approved) {
    return fallbackStaticParse(ctx);
  }
}
```

---

## 6. 完整实战示例

### 6.1 示例 A：应用内 WebView 模式搜索源（附带去广告与美化脚本）

如果目标网站采用重度前端渲染或加密 DRM，只需提供搜索链接参数及独立的 WebView 去广告/美化 `.js` 文件，无需编写原生解析 `script.js`，也无需声明 `episodes` 和 `video`：

`manifest.yaml`：
```yaml
name: "示例网页模式源"
icon: "icon.png"
packageName: "com.example.webviewsource"
versionName: "1.0.0"
versionCode: 1
compatibleParserVersion: "^1.0.0"
description: "退回应用内 WebView 搜索观看并自动注入去广告与美化脚本"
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

*（若目标网站搜索表单要求 `POST` 提交，只需将 `method` 改为 `"POST"`、`bodyEncoding` 设为 `"form"` 即可。）*

---

### 6.2 示例 B：完整三阶段原生解析源（多播放线路 + 二次加密 API 请求）

适配典型多线路番剧站：
1. **搜索阶段**：解析 HTML 搜索结果列表中的标题和详情链接。
2. **剧集列表阶段**：解析多条播放线路（`线路一`、`线路二`）及其下属剧集列表，并将上下文记录到共享 `storage`。
3. **视频解析阶段**：从播放页 `<script>` 中提取 `player_aaaa` 配置，进行 Base64/URL 解码，若不是直链则附带 MD5 签名调用二次解析 API 获取最终 `.m3u8` 播放地址及防盗链 `Referer` 请求头。

`manifest.yaml`：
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

`script.js`：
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

  // 演示跨功能持久化存储：保存最近访问的详情页地址供后续阶段按需读取
  storage.set("lastDetailUrl", ctx.url);

  return { lines };
}

function parseVideo(ctx) {
  const doc = html.parse(ctx.html, ctx.url);

  // 从内联 <script> 中提取 var player_aaaa = {...}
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
    throw new Error("未能在播放页中找到播放器配置数据。");
  }

  let rawStream = playerConfig.url;
  if (playerConfig.encrypt === 1) {
    rawStream = codec.urlDecode(rawStream);
  } else if (playerConfig.encrypt === 2) {
    rawStream = codec.urlDecode(atob(rawStream));
  }

  // 若解码后已经是可播放的 m3u8 / mp4 直链，直接返回
  if (/^https?:\/\/.+\.(m3u8|mp4)(\?|$)/i.test(rawStream)) {
    return {
      url: rawStream,
      headers: { Referer: ctx.url }
    };
  }

  // 否则发起后续 HTTP POST 请求换取真实播放直链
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
    throw new Error("视频解析接口未返回有效播放地址。");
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

### 6.3 示例 C：需要验证码 / Cookie 人机验证的搜索源

部分网站对搜索接口开启了图形验证码或反爬人机校验（`requiresCookieVerification: true`）。同时本例还演示了“第一级原生搜索 + 第二级跳转浏览器选集（`supportsNativeEpisodes: false`）”的混合配置：

`manifest.yaml`（功能部分节选）：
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

*（注意：由于 `episodes.supportsNativeEpisodes` 为 `false`，点击搜索结果后即直接打开应用内 WebView 选集，因此无需再声明 `features.video`。）*

`script.js`：
```javascript
function parseSearch(ctx) {
  // 在 parseSearch（及 parseEpisodes / parseVideo）中自行判断 Cookie 是否缺失或过期：
  if (!cookies.get("verify_pass") || ctx.status === 403 || ctx.html.includes("id=\"captcha-form\"")) {
    bgm.invalidateCookiesAndRequireVerification("验证码已过期，请点击完成验证");
  }

  const doc = html.parse(ctx.html, ctx.url);
  return doc.select("div.result-row > a").map(a => ({
    title: a.text().trim(),
    detailUrl: a.absUrl("href")
  }));
}
```

---

## 7. 模块签名、更新校验与打包命令

当搜索源检测更新并准备用新压缩包覆盖旧版本时，`SourceSignatureVerifier.verifyUpdate` 会依次执行三项安全校验：
1. **包名一致性**：`新模块.packageName == 已安装模块.packageName`。
2. **版本代码递增**：`新模块.versionCode > 已安装模块.versionCode`。
3. **签名身份钉扎（Pinning）与完整性校验**：若已安装模块带有签名，新模块必须携带**完全相同的签名公钥/令牌身份**，且通过包内容加密验签。

解析器支持以下两种签名方式：

### 方式一：发布者令牌匹配（简单模式）

在 `manifest.yaml` 中填写固定的发布者签名标识字符串：
```yaml
signature: "com.example.dev:publisher-token-2026"
```
更新时要求候选包携带完全一致的 `signature` 字符串。

### 方式二：Ed25519 非对称加密签名（生产环境强烈推荐）

使用 Ed25519 私钥对压缩包内所有文件的 SHA-256 摘要进行数字签名。即使 `updateUrl` 所在服务器被第三方劫持，攻击者没有你的私钥也无法伪造任何合法的更新包，同时能检测压缩包内任何单字节篡改。

#### 第一步：生成 Ed25519 密钥对（仅需首次生成一次）

请妥善保管私钥 `private.pem`（切勿放入 ZIP 包内），并将导出的公钥填入 `manifest.yaml`：

```bash
openssl genpkey -algorithm ED25519 -out private.pem
openssl pkey -in private.pem -pubout -outform DER | base64
```
*（解析器同时兼容 OpenSSL 导出的 44 字节 SPKI DER Base64 公钥以及 32 字节原始 Ed25519 Base64/Hex 公钥。）*

将输出的 Base64 公钥写入 `manifest.yaml`：
```yaml
signature: "ed25519:MCowBQYDK2VwAyEA..."
```

#### 第二步：计算规范化文件摘要、生成 `SIGNATURE` 并打包 `.zip`

独立 `SIGNATURE` 文件的规范化待签名内容（Canonical Payload）构造规则如下：
将模块根目录下**除 `SIGNATURE` 以外的所有文件**按 UTF-8 相对路径字典序升序排列，逐行拼接：
```text
<相对路径>\t<文件字节的小写sha256十六进制摘要>\n
```

将以下一键签名打包脚本保存为 `pack_source.py`（需安装 `cryptography`：`pip install cryptography`）：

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

    print(f"已完成签名与打包（共 {len(files)} 个文件）-> {output_zip}")

if __name__ == "__main__":
    build_signed_package(sys.argv[1], sys.argv[2], sys.argv[3])
```

执行一键签名并打包：
```bash
python3 pack_source.py ./my-source ./private.pem ./my-source-v1.0.0.zip
```

如果不使用 Ed25519 签名，也可直接使用系统 `zip` 命令打包：
```bash
cd my-source && zip -r ../my-source.zip manifest.yaml icon.png script.js -x "*.DS_Store"
```

### 远程检测更新清单规范（`updateUrl` YAML 格式）

当搜索源在 `manifest.yaml` 中配置了 `updateUrl`（例如 `https://example.com/modules/fullnative/update.yaml`）时，源管理模块（`BgmSourceModule`）中的 `SourceUpdateClient` 会对该地址发起 HTTP `GET` 请求，并按如下 UTF-8 YAML 映射格式解析远程更新清单：

```yaml
packageName: "com.example.fullnative"                  # 可选：若填写则必须与已安装模块的 packageName 完全一致
versionName: "1.1.0"                                   # 必填：新版本展示版本号
versionCode: 2                                         # 必填：正整数（大于已安装模块的 versionCode 时判定有新版本）
downloadUrl: "./releases/fullnative-v1.1.0.zip"        # 必填：新 .zip 下载链接（支持完整 http/https 链接，或相对于 updateUrl 的相对路径）
compatibleParserVersion: "^1.0.0"                      # 可选：SemVer 版本范围，在下载 .zip 前提前预检当前引擎是否兼容
sha256: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" # 可选：新 .zip 文件的 64 位小写十六进制 SHA-256 摘要
changelog: |-                                          # 可选：更新日志，将在应用更新弹窗中展示给用户
  - 修复播放页接口签名变更
  - 新增高清备用线路解析
```

#### 更新校验与覆盖流程
1. `SourceUpdateClient` 请求 `updateUrl` 并比对 `远程 versionCode` 与 `已安装 versionCode`。
2. 若 `远程 versionCode <= 已安装 versionCode`，提示用户当前已是最新版本。
3. 若声明了 `compatibleParserVersion` 且当前内置 `BgmSourceParser` 版本不满足该范围，将在下载前直接提醒用户先升级应用版本。
4. 用户确认更新后，客户端从 `downloadUrl` 下载新 `.zip` 包并依次执行校验：
   - 若更新清单提供了 `sha256`，先校验下载字节流的 SHA-256 哈希值是否一致；
   - 调用 `SourceSignatureVerifier.verifyUpdate` 校验包名一致、`versionCode` 严格递增、发布者签名身份（Ed25519 公钥或发布者令牌）与旧版本一致，并验证新包所有文件的加密签名完整性；
   - 全部通过后，`SourceModuleStore` 原子替换本地 `.zip` 包与图标缓存，同时**完整保留**该源原有的启用开关状态、列表优先级顺序以及持久化存储中的所有键值与 Cookie 数据。

---

## 8. 运行限制、常见问题排查与最佳实践

| 资源 / 安全限制项 | 默认上限 | 说明 |
| --- | --- | --- |
| 单次 JS 函数调用允许发起的后续 HTTP 请求数 | `25` 次 | 超出将抛出 `httpRequestLimitExceeded`，避免死循环请求。请勿在 `parseSearch` 中对每条搜索结果逐一发起子请求。 |
| HTTP 单次请求默认超时 | `20` 秒 | 可在 `http.get(url, { timeout: 15 })` 中按需调整。 |
| ZIP 包最大文件数量 | `512` 个 | 保持模块精简（清单、图标、脚本、签名）。 |
| ZIP 单文件 / 整包最大解压体积 | `16 MB` / `64 MB` | 按解压后实际字节数计算。 |

### 常见问题排查（FAQ）
1. **调用 `el.absUrl("href")` 返回空字符串 `""`**：
   请检查调用 `html.parse(ctx.html, ctx.url)` 时是否漏传了第二个参数 `ctx.url`。若未传 `baseUrl`，DOM 树内无法知晓当前网页域名（注：即便直接返回相对路径给 `detailUrl` / `playPageUrl` / `url`，解析器外层也会自动基于 `ctx.url` 补全，但在 DOM 内部调用 `absUrl` 需要传入 `ctx.url`）。
2. **解析出的中文/日文标题出现乱码**：
   部分老旧站点使用 `GBK` / `GB18030` 或 `Shift_JIS` 编码，且未在 HTTP `Content-Type` 响应头中声明 `charset`。只需在 `manifest.yaml` 对应功能的 `encoding` 字段（或 `http.get` 的 `{ encoding: "gbk" }`）显式指定 `"gbk"` 或 `"shift_jis"` 即可。
3. **WebView 验证通过了，但后续原生请求依然返回 `403`**：
   Cloudflare 等反爬防火墙会将验证 Cookie（如 `cf_clearance`）与当时的 `User-Agent` 强绑定。请在 `manifest.yaml` 顶层统一配置真实的浏览器 `userAgent`，且**不要**在 JS `http.get` 请求头中临时更换成其它 `User-Agent`（内置 `WKWebView` 验证页会自动复用清单中配置的同一个 `userAgent`）。
4. **解析出了 `.m3u8` / `.mp4` 链接，但播放器加载报 `403 Forbidden`**：
   绝大多数视频 CDN 均开启了 `Referer` 防盗链校验。请在 `parseVideo(ctx)` 中返回对象形式 `{ url: streamUrl, headers: { Referer: ctx.url, "User-Agent": ctx.userAgent } }`。
