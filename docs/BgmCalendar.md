# BgmCalendar

## Status

Data layer and calendar tab UI implemented; wired into `MainTabBarController`.

## Responsibility

Bangumi calendar feature. Fetches and models the daily broadcast schedule
(`GET /calendar`, operation `getCalendar`) from the Bangumi API and renders the
weekly broadcast grid starting from the current system weekday.

## Structure

- `Modules/BgmCalendar/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmCalendar/Sources/BgmCalendar/CalendarModels.swift` — response models and display helpers (`displayTitle`, `preferredCoverURL`).
- `Modules/BgmCalendar/Sources/BgmCalendar/CalendarClient.swift` — network client.
- `Modules/BgmCalendar/Sources/BgmCalendar/CalendarOrdering.swift` — weekday ordering starting from the system weekday.
- `Modules/BgmCalendar/Sources/BgmCalendar/CalendarViewController.swift` — entry UIViewController for the calendar tab.
- `Modules/BgmCalendar/Sources/BgmCalendar/CalendarWeekdayHeaderView.swift` — section header showing the weekday title.
- `Modules/BgmCalendar/Sources/BgmCalendar/CalendarSubjectCell.swift` — 3-column anime card cell (placeholder icon, cover image with fade-in reveal, title, rating, watching count).
- `Modules/BgmCalendar/Sources/BgmCalendar/CalendarImageLoader.swift` — cover image loader with ImageIO downsampling, off-main-thread decoding, memory/disk caching, and in-flight deduplication.
- `Modules/BgmCalendar/Sources/BgmCalendar/BgmCalendar.swift` — module version constant.
- `Modules/BgmCalendar/Tests/BgmCalendarTests/` — decoding, client, ordering, and display helper tests.

## Dependencies

- `BgmCore`
- Foundation (including `URLSession`)
- UIKit (for the calendar view controller and collection views)

## Public API

- `CalendarViewController` — entry view controller for the calendar tab; displays
  weekday sections ordered from today with a 3-column card grid (cover image,
  title, rating score, watching count) and exposes an optional `onSelectSubject`
  callback for card taps. A search button in the navigation bar reveals an inline
  `UISearchController`; typing filters the loaded calendar by title, and the
  return key reports the keyword through the optional `onSearchKeyword` callback.
  When the keyword matches nothing in the calendar, the list shows
  “日历中没有，需要回车搜索详细的番剧”.
- `CalendarOrdering` — converts `Date` to Bangumi weekday (`1` = Monday … `7` = Sunday)
  and rotates `[CalendarDay]` to start from the current weekday.
- `CalendarClient` — fetches the calendar.
  - `fetchCalendar() async throws -> [CalendarDay]` — `GET /calendar`; no parameters
    and no authentication required.
  - Configurable `baseURL` (default `https://api.bgm.tv`), `userAgent`
    (default `BgmDownloader/1.0 (m20.bgm.downloader.v5; iOS)`) and `session`.
  - Throws `CalendarClientError` for non-200 HTTP responses and invalid responses.
- Models (all `Codable`, `Equatable`, `Sendable`):
  - `CalendarDay` — `weekday` + `items`.
  - `CalendarWeekday` — `en`, `cn`, `ja`, `id` (1 = Monday … 7 = Sunday), plus `displayTitle`.
  - `CalendarSubject` — subject fields from `Legacy_SubjectSmall`; snake_case
    API keys map to camelCase (`nameCn`, `airDate`, `airWeekday`, `epsCount`), plus
    `displayTitle` and `preferredCoverURL` (upgrades `http` cover URLs to `https`).
  - `CalendarImages` — cover URLs; the API returns `null` for subjects without a cover.
  - `CalendarRating` — `total`, `count` (score → number of votes), `score`.
  - `CalendarCollection` — `wish`, `collect`, `doing`, `onHold`, `dropped`;
    all optional because the API usually returns only a subset.
- `BgmCalendar.version` — module version string used in the default User-Agent.

## Notes

- The Bangumi API requires a descriptive User-Agent containing an app name and,
  for distributed apps, a version. Pass a custom `userAgent` when customizing
  the client.
- Cover image URLs returned by `GET /calendar` may use `http://`; `preferredCoverURL`
  upgrades them to `https://` to comply with App Transport Security.
- Card taps emit `CalendarSubject` through `onSelectSubject`; the App target
  handles navigation to keep `BgmCalendar` decoupled from other feature modules.
- Calendar search filters the already loaded data only; the keyword submission
  path emits through `onSearchKeyword` so the App target can open the
  `BgmSearch` result page. `BgmCalendar` does not depend on `BgmSearch`.
- Keyword submission accepts several paths because third-party input methods
  handle the return key differently: `searchBarSearchButtonClicked`, the text
  field's `.editingDidEndOnExit` control event, a line break inserted into the
  text. All paths funnel into one submission entry point that ignores duplicate
  submissions of the same keyword within one second.
- An active `UISearchController` is presented modally over the navigation
  controller, and UIKit silently drops a push issued while that presentation is
  still up or mid-dismissal. The submitted keyword is therefore held until the
  search overlay is gone (`didDismissSearchController`, with a bounded polling
  fallback) and only then emitted through `onSearchKeyword`.
- The search bar is detached from the navigation item right before the result
  page is pushed, and again on `viewWillAppear`, so returning from the result
  page never leaves it floating above the calendar.

## Validation

Only syntax/file-format validation is performed by default. Building, running,
and test execution require explicit user approval.
