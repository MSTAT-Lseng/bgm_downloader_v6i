# Architecture

## Overview

The app is a native iOS application written in Swift with UIKit. The Xcode
project contains a single App target (`BgmDownloader`). Every feature is a
local Swift Package under `Modules/`.

The BgmCalendar, BgmSubjectDetail, and BgmFavorite modules are implemented
(data layer + UI): `BgmCalendar` and `BgmFavorite` are wired as the calendar
and favorites tabs, tapping a subject pushes `SubjectDetailViewController` via
the App target, and the detail screen's favorite button reflects local
collection state and presents `FavoriteEditorViewController`. Other feature
modules are still skeletons with `// TODO:` placeholders.

## Dependency direction

```
App target  ->  feature modules  ->  BgmCore
```

- `BgmCore` must not depend on feature modules.
- Feature modules must not depend on each other.
- Feature modules may depend only on `BgmCore`, Foundation and UIKit unless the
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
| BgmLogger | Logging (levels + console output) | [BgmLogger.md](BgmLogger.md) |
| BgmComments | Bangumi subject 吐槽 fetch + parse + UI | [BgmComments.md](BgmComments.md) |

## App composition

`MainTabBarController` is the root view controller with four tabs: calendar,
favorites, sources, and settings. The calendar and favorites tabs are backed by
`CalendarViewController` and `FavoritesViewController`; the remaining two tabs
show placeholder screens until their modules are implemented. Each feature
module exposes its own entry point, which the App target wires into the
corresponding tab.

## Validation policy

Only syntax/file-format validation is performed by default. Building, running,
and test execution require explicit user approval.
