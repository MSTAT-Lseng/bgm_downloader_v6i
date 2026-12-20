# BgmSearch

## Status

Keyword search over Bangumi anime subjects implemented; result page wired into
`MainTabBarController` from the calendar search bar.

## Responsibility

Bangumi search feature. Queries the Bangumi search endpoint
(`POST /v0/search/subjects`, operation `searchSubjects`) and renders the matching
anime subjects so the host app can open a subject detail page.

## Structure

- `Modules/BgmSearch/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmSearch/Sources/BgmSearch/SearchModels.swift` — response models and display helpers (`displayTitle`, `preferredCoverURL`).
- `Modules/BgmSearch/Sources/BgmSearch/SearchClient.swift` — network client.
- `Modules/BgmSearch/Sources/BgmSearch/SearchResultsViewController.swift` — result list UIViewController.
- `Modules/BgmSearch/Sources/BgmSearch/SearchResultCell.swift` — result row (cover, titles, air date, rating).
- `Modules/BgmSearch/Sources/BgmSearch/SearchImageLoader.swift` — cover image loader with ImageIO downsampling, off-main-thread decoding, and memory/disk caching.
- `Modules/BgmSearch/Sources/BgmSearch/BgmSearch.swift` — module version constant and logger.
- `Modules/BgmSearch/Tests/BgmSearchTests/` — placeholder tests.

## Dependencies

- `BgmCore`
- `BgmLogger`
- Foundation (including `URLSession`)
- UIKit (for the result list)

## Public API

- `SearchResultsViewController` — result page for one keyword.
  - `init(keyword:client:onSelectSubject:)`; the keyword is trimmed and used as the page title.
  - Exposes `onSelectSubject` with the tapped `SearchSubject`; the App target
    handles navigation to the detail page.
- `SearchClient` — queries the search endpoint.
  - `searchSubjects(keyword: String) async throws -> SearchSubjectPage` — `POST /v0/search/subjects`
    with a JSON body `{ "keyword": …, "filter": { "type": [2] } }` and `limit`/`offset`
    as query parameters.
  - Configurable `baseURL` (default `https://api.bgm.tv`), `userAgent`
    (default `BgmDownloader/1.0 (m20.bgm.downloader.v5; iOS)`), `session`, and `limit`
    (default 20).
  - Throws `SearchClientError` for an empty keyword, non-200 HTTP responses, and invalid responses.
- Models (all `Codable`, `Equatable`, `Sendable`):
  - `SearchSubjectPage` — `data`, `total`, `limit`, `offset`.
  - `SearchSubject` — `id`, `name`, `nameCn` (`name_cn`), `date`, `images`, `rating`,
    plus `displayTitle` and `preferredCoverURL` (upgrades `http` cover URLs to `https`).
  - `SearchImages` — cover URLs.
  - `SearchRating` — `rank`, `total`, `count`, `score`.
- `BgmSearch.version` — module version string used in the default User-Agent.

## Notes

- The top-level `type` field in the request body is ignored by the API; anime
  filtering must be sent as `filter.type: [2]`. Verified against the live endpoint.
- `limit` and `offset` are only honored as query parameters; values inside the
  JSON body are ignored. The client sends them as query parameters and requests
  a single page (no paging UI).
- An empty keyword is rejected client-side with `SearchClientError.emptyKeyword`
  instead of calling the API.
- Result taps emit `SearchSubject` through `onSelectSubject`; the App target
  builds the detail page so `BgmSearch` stays decoupled from `BgmSubjectDetail`.
- Result rows vertically center the text block against the cover; the row height
  is fixed at `SearchResultCell.rowHeight`, so long titles are truncated rather
  than growing the row.

## Validation

Only syntax/file-format validation is performed by default. Building, running,
and test execution require explicit user approval.
