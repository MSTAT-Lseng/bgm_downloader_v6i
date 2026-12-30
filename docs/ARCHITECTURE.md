# Architecture

## Overview

The app is a native iOS application written in Swift with UIKit. The Xcode
project contains a single App target (`BgmDownloader`). Every feature is a
local Swift Package under `Modules/`.

The BgmCalendar, BgmSubjectDetail, BgmComments, BgmFavorite, BgmSourceParser,
BgmSourceModule, BgmImportExport, and BgmSettings modules are implemented: `BgmCalendar`,
`BgmFavorite`, `BgmSourceModule`, and `BgmSettings` back the four root tabs,
tapping a subject pushes `SubjectDetailViewController` (with injected
`BgmComments` panel) via the App target, and the detail screen's favorite button
presents `FavoriteEditorViewController`. `BgmSearch` and `BgmCore` remain
skeletons pending implementation.

## Dependency direction

```
App target  ->  feature modules  ->  BgmCore
```

- `BgmCore` must not depend on feature modules.
- Feature modules must not depend on each other unless explicitly approved (such as `BgmSourceModule -> BgmSourceParser`, `BgmImportExport -> BgmFavorite` + `BgmSourceModule` + `BgmURLRewrite`, and all feature modules -> `BgmLogger`).
- Feature modules may depend only on `BgmCore`, `BgmLogger`, Foundation and UIKit unless the
  user explicitly approves another dependency.

## Module list

| Module | Responsibility | Doc |
| --- | --- | --- |
| BgmCore | Shared foundation types/utilities | [BgmCore.md](BgmCore.md) |
| BgmCalendar | Bangumi calendar | [BgmCalendar.md](BgmCalendar.md) |
| BgmSubjectDetail | Subject detail | [BgmSubjectDetail.md](BgmSubjectDetail.md) |
| BgmSearch | Bangumi search | [BgmSearch.md](BgmSearch.md) |
| BgmFavorite | Bangumi favorites | [BgmFavorite.md](BgmFavorite.md) |
| BgmSourceParser | Search source ZIP/YAML/JS parser engine | [BgmSourceParser.md](BgmSourceParser.md) |
| BgmSourceModule | Search source management | [BgmSourceModule.md](BgmSourceModule.md) |
| BgmSettings | App settings | [BgmSettings.md](BgmSettings.md) |
| BgmImportExport | Favorites + search source import/export | [BgmImportExport.md](BgmImportExport.md) |
| BgmLogger | 4-level (`v/i/w/e`) logging, local persistence, and log viewer UI | [BgmLogger.md](BgmLogger.md) |
| BgmComments | Bangumi subject 吐槽 fetch + parse + UI | [BgmComments.md](BgmComments.md) |
| BgmURLRewrite | URL rewrite rule store, engine, and management UI | [BgmURLRewrite.md](BgmURLRewrite.md) |
| BgmOnboarding | First-launch onboarding sheet and preset module catalog | [BgmOnboarding.md](BgmOnboarding.md) |
| BgmDownload | Video caching, HLS download/remux, and offline download management | [BgmDownload.md](BgmDownload.md) |

## App composition

`MainTabBarController` is the root view controller with four tabs: calendar,
favorites, sources, and settings, backed respectively by
`CalendarViewController`, `FavoritesViewController`,
`SourceManagementViewController`, and `SettingsViewController`. Each feature
module exposes its own entry point, which the App target wires into the
corresponding tab. On first launch (until `OnboardingPreferences.hasCompletedOnboarding`
is `true`), `MainTabBarController` presents `OnboardingViewController` as a
non-dismissible sheet and defers the launch-time update check until completion.

## Validation policy

Only syntax/file-format validation is performed by default. Building, running,
and test execution require explicit user approval.
