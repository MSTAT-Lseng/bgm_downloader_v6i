<p align="center">
  <img src="icon.png" alt="番剧下载图标" width="96" height="96" />
</p>

<h1 align="center">番剧下载 iOS 端</h1>

<p align="center">
  原生 iOS 番剧信息浏览与插件化看番工具，基于 Swift + UIKit 开发。
</p>

<p align="center">
  <img src="https://img.shields.io/badge/%20-iOS%2015.0%2B-555555?logo=apple&logoColor=white&labelColor=green" alt="iOS 15.0+"> 
  <img src="https://img.shields.io/static/v1?label=%20&message=Swift%2FUIKit&color=555555&logo=swift&logoColor=white&labelColor=F05138" alt="Swift/UIKit"> 
  <img src="https://img.shields.io/github/license/MSTAT-Lseng/bgm_downloader_v6i?label=%20&color=555555&logo=opensourceinitiative&logoColor=white&labelColor=007EC6" alt="License">
  <a href="https://mstat.top/bgm_downloader/" target="_blank" rel="noopener noreferrer">
    <img src="https://img.shields.io/static/v1?label=%20&message=Website&color=555555&logo=safari&logoColor=white&labelColor=8957E5" alt="Website">
  </a>
</p>

## 应用截图

<table>
  <tr>
    <td align="center">
      <img src="docs/Screenshots/1_calendar.PNG" alt="番剧日历" width="260" /><br />
      <sub>番剧日历</sub>
    </td>
    <td align="center">
      <img src="docs/Screenshots/4_detail.PNG" alt="番剧详情与吐槽" width="260" /><br />
      <sub>番剧详情与吐槽</sub>
    </td>
    <td align="center">
      <img src="docs/Screenshots/3_source.PNG" alt="搜索源管理" width="260" /><br />
      <sub>搜索源管理</sub>
    </td>
  </tr>
  <tr>
    <td align="center">
      <img src="docs/Screenshots/2_favorite.PNG" alt="番剧收藏" width="260" /><br />
      <sub>番剧收藏</sub>
    </td>
    <td align="center">
      <img src="docs/Screenshots/5_search.PNG" alt="番剧搜索" width="260" /><br />
      <sub>番剧搜索</sub>
    </td>
    <td align="center">
      <img src="docs/Screenshots/6_play.PNG" alt="播放与选集" width="260" /><br />
      <sub>播放与选集</sub>
    </td>
  </tr>
</table>

## 软件介绍

**番剧下载**是一个用纯原生 UIKit 写的 iOS 看番工具。软件本身不包含任何影视资源，只负责提供番剧信息浏览、本地收藏管理以及一套可扩展的搜索源解析与播放框架。

主要功能：

- **番剧日历与搜索**：接入 Bangumi（番组计划）数据，按星期查看每日新番放送，支持关键词搜索条目。
- **详情与吐槽**：查看番剧简介、标签、评分以及 Bangumi 吐槽区。
- **本地收藏**：支持记录收藏状态、个人评分和备注，全部保存在本地，不需要登录账号。
- **插件化搜索源**：通过导入 `.zip` 格式的搜索源模块来扩展看番来源，支持排序、启停、在线检查更新以及签名校验。
- **内置播放器**：集成基于 FFmpeg 的 FSPlayer，支持横竖屏切换、画中画（PiP）、倍速播放和长按二倍速快进。双击画面左侧快退 10 秒，双击右侧快进 10 秒，滑动可调节亮度、音量和进度。
- **辅助工具**：提供收藏/搜索源/URL 重写规则的打包导入导出、非 WebView 请求的正则 URL 重写、本地运行日志查看与导出，以及 WebView 缓存清理。

## 二次开发注意事项

如果你想自己编译、魔改或者基于这个工程做二次开发，下面几件事建议提前留意：

1. **环境与依赖**
   - 工程文件为 `BgmDownloader.xcodeproj`，最低部署目标为 **iOS 15.0**。
   - 不使用 CocoaPods，所有第三方库都通过 Swift Package Manager 管理。首次用 Xcode 打开工程时，需要等待 SPM 拉取 `SwiftSoup`、`ZIPFoundation`（`0.9.19`）和 `FSPlayer`（`debugly/fsplayer-spm` `1.1.5`）。

2. **项目结构与模块边界**
   - 业务代码全部拆在 `Modules/` 目录下，作为本地 Swift Package 独立维护（包含日历、详情、吐槽、搜索、收藏、搜索源解析器、搜索源管理、设置、导入导出、URL 重写、日志、首次引导等模块），App 主工程只负责组装页面和注入回调。
   - 详细架构与模块依赖关系可以看 [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)，各模块也有对应的说明文档放在 `docs/` 下。
   - 如果你打算配合 AI 编程工具修改代码，根目录的 [`AGENTS.md`](AGENTS.md) 里写了模块边界和编码约定（例如 UI 文案用中文、代码注释和模块文档用英文等），可以直接让工具参考。

3. **自行分发前需要修改的配置**
   - **Bundle ID**：默认包名为 `m20.bgm.downloader.v5`，真机调试或自签打包前请改成你自己的 Bundle ID 和签名团队。
   - **官网与更新检查**：设置页中的官网链接以及应用更新检查接口（`AppUpdateClient.defaultManifestURL`）目前指向原作者服务器；如果自己维护分支，记得改掉对应地址。更新配置格式参考 [`ServerConfig/app-update.json.example`](ServerConfig/app-update.json.example)。
   - **推荐模块列表**：首次启动引导和“安装推荐模块”默认从远端拉取 `preset_list.json`（定义在 `BgmOnboarding` 模块），需要独立维护模块源的话可以替换该地址。
   - **应用图标**：根目录 `icon.png` 是原始图标，工程内的 AppIcon 资源位于 `BgmDownloader/Resources/Assets.xcassets/AppIcon.appiconset/`。

4. **FSPlayer 协议提醒**
   - 播放内核使用的 `FSPlayer` 采用 **LGPL-2.1-or-later** 协议，且内部静态链接了 FFmpeg。如果你准备对外分发打包好的应用，请务必先阅读 [`docs/FSPlayerIntegration.md`](docs/FSPlayerIntegration.md) 中的协议说明并做好合规检查。

## 搜索源模块开发

搜索源模块是一个 `.zip` 压缩包，核心文件就两个：

- `manifest.yaml`：声明模块名称、包名、版本号、更新地址、请求模板以及支持的能力。
- `script.js`（可选）：运行在 `JavaScriptCore` 沙箱里的解析脚本，引擎内置了基于 `SwiftSoup` 的 HTML DOM 解析（`html`）、网络请求（`http`）、按模块隔离的持久化存储（`storage` / `cookies`）以及常用编解码与哈希工具（`codec`）。

模块能力采用**三级渐进式回退**设计（搜索 → 选集 → 视频流解析）。每一级都可以按站点情况自由决定是写原生 JS 解析，还是直接交给内置 WebView 加载网页；WebView 模式下还可以挂接独立的 `.js` 文件用来去广告或美化页面。如果目标站有反爬或人机验证，也可以通过配置 `requiresCookieVerification` 唤起验证网页，拿到 Cookie 后再继续原生解析。

### 推荐方式：许愿式编程

不用从头啃完整个规范，直接把项目里的开发文档发给常用的 AI 工具（如 Claude、ChatGPT、Gemini 等）来生成模块是最省事的：

1. 将 [`docs/SOURCE_MODULE_DEVELOPER_GUIDE.md`](docs/SOURCE_MODULE_DEVELOPER_GUIDE.md)（或中文版 [`docs/SOURCE_MODULE_DEVELOPER_GUIDE.zh-CN.md`](docs/SOURCE_MODULE_DEVELOPER_GUIDE.zh-CN.md)）作为上下文发给 AI。
2. 把目标网站的搜索页、详情页、播放页的网页源码（或抓包接口结构）贴给 AI，告诉它你希望做到哪一级（比如只做 WebView 去广告，或者三段全原生解析）。
3. 让 AI 按文档规范生成 `manifest.yaml` 和 `script.js`，打包成 `.zip` 后直接导入 App 测试。

**调试小提示**：脚本里可以直接用 `console.log` / `console.error` 输出调试信息，运行后在 App 的 **设置 → 查看日志** 中筛选 `BgmSourceParser` 模块就能看到完整日志和报错堆栈，发回给 AI 修 Bug 非常方便。

如果想手动编写或给模块加 Ed25519 防篡改签名、配置远端自动更新，文档第 6、7 节有完整示例和打包脚本。

## 鸣谢

- [Bangumi (番组计划)](https://bgm.tv/) — 提供番剧日历、搜索、条目详情与吐槽数据
- [FSPlayer](https://github.com/debugly/fsplayer) — 视频播放引擎
- [SwiftSoup](https://github.com/scinfu/SwiftSoup) — HTML 解析库
- [ZIPFoundation](https://github.com/weichsel/ZIPFoundation) — ZIP 归档处理

## 免责声明

本项目仅用于技术学习与交流，应用本身不提供、不存储、不分发任何视频或版权内容。搜索源模块由用户自行编写或从第三方获取，使用本软件及第三方模块所产生的一切后果与法律责任均由使用者自行承担。

## 开源协议

本项目基于 [GNU General Public License v3.0](LICENSE) 协议开源。
