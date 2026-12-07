# Architecture

## Overview

The app is a native iOS application written in Swift with UIKit. The Xcode
project contains a single App target (`BgmDownloader`). Every feature is a
local Swift Package under `Modules/`.

The current repository is a skeleton: no business behavior is implemented.
Placeholders use `// TODO:` comments.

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
| BgmSearch | Bangumi search | [BgmSearch.md](BgmSearch.md) |
| BgmFavorite | Bangumi favorites | [BgmFavorite.md](BgmFavorite.md) |
| BgmSourceModule | Search source management | [BgmSourceModule.md](BgmSourceModule.md) |
| BgmSettings | App settings | [BgmSettings.md](BgmSettings.md) |
| BgmLogger | Logging (levels + console output) | [BgmLogger.md](BgmLogger.md) |

## App composition

`MainTabBarController` is the root view controller. It currently has no tabs.
Each feature module will expose its own entry point; the App target wires those
entry points into tabs when the modules are implemented.

## Validation policy

Only syntax/file-format validation is performed by default. Building, running,
and test execution require explicit user approval.
