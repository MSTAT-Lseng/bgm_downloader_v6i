# Architecture

## Overview

The app is a native iOS application written in Swift with UIKit. The Xcode
project contains a single App target (`BgmDownloader`). Every feature is a
local Swift Package under `Modules/`.

The BgmCalendar and BgmSubjectDetail modules are implemented (data layer + UI):
`BgmCalendar` is wired as the calendar tab and tapping a card pushes
`SubjectDetailViewController` via the App target. BgmFavorite has a local
persistence data layer but no UI yet. Other feature modules are still skeletons
with `// TODO:` placeholders.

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
| BgmSourceModule | Search source management | [BgmSourceModule.md](BgmSourceModule.md) |
| BgmSettings | App settings | [BgmSettings.md](BgmSettings.md) |
| BgmLogger | Logging (levels + console output) | [BgmLogger.md](BgmLogger.md) |

## App composition

`MainTabBarController` is the root view controller with four tabs: calendar,
favorites, sources, and settings. The calendar tab is backed by the implemented
`CalendarViewController`; the other three tabs show placeholder screens until
their modules are implemented. Each feature module exposes its own entry point,
which the App target wires into the corresponding tab.

## Validation policy

Only syntax/file-format validation is performed by default. Building, running,
and test execution require explicit user approval.
