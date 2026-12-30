# AGENTS.md

This file is the short, entry-level guide for AI agents. Keep it under 200 lines.

## Project

- Native iOS app, Swift + UIKit, deployment target iOS 15+.
- Bundle ID: `m20.bgm.downloader.v5`; display name: 番剧下载.
- Xcode project: `BgmDownloader.xcodeproj` (App target `BgmDownloader`).
- Modules are local Swift Packages under `Modules/`, each with its own `Package.swift`, `Sources/`, `Tests/`.
- App entry files: `BgmDownloader/App/`. App icon: `BgmDownloader/Resources/Assets.xcassets/AppIcon.appiconset/`.
- Detailed module notes live in `docs/`, not here.

## Golden rules

1. Build like Lego: implement one module at a time, keep modules independent.
2. Do NOT invent features, APIs, UI, or data beyond what the user explicitly requested. Prefer `// TODO:` placeholders over guessing.
3. If anything is unclear, ask the user before implementing. Do not assume.
4. Language: user-facing UI strings in Chinese; everything else in code (comments, identifiers such as variable names, etc.) in English. README.md in Chinese; all other docs in English.
5. AGENTS.md must stay concise (<200 lines). Put module-specific notes in `docs/` only when important.
6. Prefer syntax-level validation. Do not build/run the app or tests unless the user explicitly agrees.
7. After code changes, check whether related docs need updating; only add genuinely important facts to docs to avoid doc spam.
8. Never commit to git unless the user explicitly confirms committing the current changes.
9. Write git commit messages in English.

## Layout

```
BgmDownloader.xcodeproj/   Xcode project (App target)
BgmDownloader/App/         AppDelegate, SceneDelegate, root tab bar
BgmDownloader/Resources/   Assets.xcassets (AppIcon)
Modules/BgmCore/           Shared foundation (no business logic)
Modules/BgmCalendar/       番剧日历
Modules/BgmSubjectDetail/  番剧详情
Modules/BgmSearch/         搜索番剧
Modules/BgmFavorite/       番剧收藏
Modules/BgmSourceParser/   搜索源解析器
Modules/BgmSourceModule/   搜索源模块
Modules/BgmSettings/       设置功能
Modules/BgmImportExport/   收藏与搜索源导入导出
Modules/BgmURLRewrite/     URL 重写
Modules/BgmOnboarding/     首次启动引导
Modules/BgmDownload/       缓存下载
docs/                      English module/architecture docs
Scripts/                   Helper scripts (empty for now)
```

## Module rules

- Confirm with the user before adding or deleting any module.
- Always explicitly tell the user which modules are being modified.
- A module may depend only on `BgmCore` and Foundation/UIKit unless the user approves more.
- Approved exceptions: `BgmSourceModule -> BgmSourceParser`; `BgmImportExport -> BgmFavorite`, `BgmSourceModule`, `BgmURLRewrite`, and `ZIPFoundation`.
- Keep module public API in its `Sources/<Module>/` files; App code only composes modules.
- Tests are placeholders until behavior exists.

## Validation

- Allowed by default: syntax/file-format checks (e.g. `plutil -lint`, `python3 -m json.tool`, `swiftc -parse` on individual Swift files).
- Not allowed without explicit user approval: `xcodebuild`, running the app, running tests, or any simulator action.
