# BgmCalendar

## Status

Data layer implemented. No UI yet.

## Responsibility

Bangumi calendar feature. Fetches and models the daily broadcast schedule
(`GET /calendar`, operation `getCalendar`) as returned by the Bangumi API.

## Structure

- `Modules/BgmCalendar/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmCalendar/Sources/BgmCalendar/CalendarModels.swift` — response models.
- `Modules/BgmCalendar/Sources/BgmCalendar/CalendarClient.swift` — network client.
- `Modules/BgmCalendar/Sources/BgmCalendar/BgmCalendar.swift` — module version constant.
- `Modules/BgmCalendar/Tests/BgmCalendarTests/` — decoding and client tests.

## Dependencies

- `BgmCore`
- Foundation (including `URLSession`)

## Public API

- `CalendarClient` — fetches the calendar.
  - `fetchCalendar() async throws -> [CalendarDay]` — `GET /calendar`; no parameters
    and no authentication required.
  - Configurable `baseURL` (default `https://api.bgm.tv`), `userAgent`
    (default `BgmDownloader/1.0 (m20.bgm.downloader.v5; iOS)`) and `session`.
  - Throws `CalendarClientError` for non-200 HTTP responses and invalid responses.
- Models (all `Codable`, `Equatable`, `Sendable`):
  - `CalendarDay` — `weekday` + `items`.
  - `CalendarWeekday` — `en`, `cn`, `ja`, `id` (1 = Monday … 7 = Sunday).
  - `CalendarSubject` — subject fields from `Legacy_SubjectSmall`; snake_case
    API keys map to camelCase (`nameCn`, `airDate`, `airWeekday`, `epsCount`).
  - `CalendarImages` — cover URLs; the API returns `null` for subjects without a cover.
  - `CalendarRating` — `total`, `count` (score → number of votes), `score`.
  - `CalendarCollection` — `wish`, `collect`, `doing`, `onHold`, `dropped`;
    all optional because the API usually returns only a subset.
- `BgmCalendar.version` — module version string used in the default User-Agent.

## Notes

- The Bangumi API requires a descriptive User-Agent containing an app name and,
  for distributed apps, a version. Pass a custom `userAgent` when customizing
  the client.
- The app's `MainTabBarController` still shows a placeholder for the calendar
  tab; wiring the module into the App target is out of scope for this module.

## Validation

Only syntax/file-format validation is performed by default. Building, running,
and test execution require explicit user approval.
