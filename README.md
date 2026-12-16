# 番剧下载

从零开始的原生 iOS 看番/下载工具工程。

## 基本信息

- 包名（Bundle ID）：`m20.bgm.downloader.v5`
- 项目名称：番剧下载
- 最低系统：iOS 15
- 技术栈：Swift + UIKit
- 工程文件：`BgmDownloader.xcodeproj`

## 当前状态

工程骨架已就位（编译配置、模块划分、图标资源）。番剧日历与番剧详情模块已实现数据层与界面（日历卡片点击可进入详情页）；其余模块仍为占位实现。

## 功能模块（规划）

| 模块 | 说明 | 状态 |
| --- | --- | --- |
| 番剧日历 | 按日期查看番剧更新 | 已实现（数据层 + 界面，已接入日历标签页） |
| 番剧详情 | 展示番剧详情与标签 | 已实现（数据层 + 界面，由日历条目进入） |
| 搜索番剧 | 搜索番剧信息 | 待实现 |
| 番剧收藏 | 收藏/管理番剧（本地持久化） | 数据层已实现（本地存储，界面待实现） |
| 搜索源解析器 | 解析并运行 ZIP/YAML/JS 搜索源模块 | 核心解析引擎与 Cookie 验证视图已实现 |
| 搜索源模块 | 管理搜索数据源 | 待实现 |
| 设置功能 | 应用版本、检查更新、官方网站 | 基础信息页已实现（检查更新预留） |
| BgmCore | 公共基础代码（非业务模块） | 骨架 |
| 日志模块 | 日志级别与控制台输出 | 基础 API 已实现 |

## 目录结构

```
BgmDownloader.xcodeproj/   Xcode 工程
BgmDownloader/App/         应用入口与根界面（AppDelegate / SceneDelegate / 根 TabBar）
BgmDownloader/Resources/   资源目录（AppIcon）
Modules/                   各功能模块（本地 Swift Package，彼此独立）
docs/                      英文设计与模块说明文档
Scripts/                   辅助脚本（暂空）
AGENTS.md                  AI 协作规则（保持简洁）
```

各模块的详细说明见 `docs/` 目录。

## 开发约定

1. 像搭积木一样逐模块推进，模块之间保持独立。
2. 不擅自添加需求之外的功能；不确定就先问。
3. 除界面文案和本 README 外，代码注释与文档按 AGENTS.md 约定书写。
4. 默认只做语法级校验；编译、运行、测试需要明确同意。

## 图标

根目录 `icon.png` 为原始图标（192×192）；已据此生成 1024×1024 的 AppIcon 资源并配置到工程中。若有高清原图，直接替换 `BgmDownloader/Resources/Assets.xcassets/AppIcon.appiconset/icon_1024.png` 即可。
