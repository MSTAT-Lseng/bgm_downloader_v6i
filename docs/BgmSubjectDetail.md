# BgmSubjectDetail

## Status

Data layer and UI implemented; pushed from the calendar and favorites tabs in `MainTabBarController`.

## Responsibility

Renders subject details, characters, and episodes from the [Bangumi API](https://bangumi.github.io/api/).

## Structure

- `Modules/BgmSubjectDetail/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/SubjectModels.swift` — response models and display helpers.
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/SubjectCharacterModels.swift` — characters, credited actors, their images, and display/URL helpers.
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/SubjectCharacterSectionView.swift` — horizontal character carousel section (`角色`) for the overview tab plus reusable top-aligned avatar view.
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/SubjectCharacterDetailViewController.swift` — half-sheet detail view displaying character portrait, role relation, type, credited voice actors, and summary.
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/SubjectColorTheme.swift` — dominant cover color analyzer and adaptive dark/light theme palette generator with WCAG contrast enforcement.
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/SubjectEpisodeModels.swift` — episode/chapter models (`SubjectEpisode`, `SubjectEpisodeType`, `SubjectEpisodePage`) and display formatting helpers.
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/SubjectDetailClient.swift` — network client and error types.
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/SubjectDetailViewController.swift` — entry UIViewController (`SubjectDetailPreview` + unblurred full-bleed cover hero fading smoothly into the cover-derived theme background, centered title and metadata pills, liquid glass watch/favorite action row, four content tabs, character carousel, expandable summary, and episode loading).
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/SubjectEpisodeSectionView.swift` — overview episode grid section with conditional chapter-type filter chips and pagination support.
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/SubjectEpisodeDetailViewController.swift` — half-sheet detail view displaying full episode Chinese/original titles, type, air date, duration, and description.
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/SubjectDetailInfoViews.swift` — shared row components and section views for Wiki infobox (Wiki tab), rating distribution, and online collection statistics (statistics tab).
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/SubjectTabBarView.swift` — 4-tab bar (`概览`, `Wiki`, `统计`, `吐槽`) with animated underline indicator and theme tint support.
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/SubjectTagFlowView.swift` — self-sizing wrapping flow layout for outlined tag chips.
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/SubjectCoverImageLoader.swift` — image loader with ImageIO downsampling, off-main-thread decoding, caching, and deduplication (shared by covers and character/actor avatars).
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/BgmSubjectDetail.swift` — module version constant.
- `Modules/BgmSubjectDetail/Tests/BgmSubjectDetailTests/` — decoding, client, error-handling, character helper, and color-analyzer tests.

## Dependencies

- `BgmCore`
- Foundation (including `URLSession`)
- UIKit (for the detail view controller and subviews)

## Public API

- `SubjectDetailViewController` — entry view controller for the subject detail screen; adapts colors from the cover image (locking to dark mode for dark-dominant covers, or providing separate light/dark palettes for light-dominant covers) and sets `hidesBottomBarWhenPushed = true`.
  - Renders the full-bleed cover without blur behind a multi-stop vertical gradient fade into the extracted theme background color. The centered title and metadata pills (air date, rating score with star icon, rating count) sit in the transition zone above the capsule action buttons: "开始观看" uses a theme-colored prominent glass fill (`UIButton.Configuration.prominentGlass()` on iOS 26+, `.filled()` fallback on iOS 15–25) with pure white text and play icon across both light and dark modes, while "收藏番剧" remains transparent (`UIButton.Configuration.clearGlass()` on iOS 26+, ultra-thin blur fallback on iOS 15–25).
  - Drives status bar legibility via `preferredStatusBarStyle`, styles its own `navigationItem` appearances and trailing bar button tint, and scopes/restores `navigationBar.tintColor` for the back button across push/pop transitions (including cancelled interactive swipe-backs) without mutating the shared `navigationBar.overrideUserInterfaceStyle` or `barStyle`.
  - Sheets presented from the detail screen inherit `.dark` (on both the presented controller and its `UISheetPresentationController` trait overrides) when the cover theme locks the page to dark mode; light-cover subjects continue to follow the system appearance.
  - Accepts `subjectID`, optional `preview: SubjectDetailPreview?`, `client`, `initialFavoriteState: SubjectFavoriteButtonState`, optional `favoriteStateProvider`, and action callbacks (`onFavoriteTapped`, `onWatchTapped`, `onMoreTapped`).
  - The navigation bar's trailing "更多" item presents a menu with "在 Bangumi 查看", which opens `https://bgm.tv/subject/{subjectID}` in the system browser via `UIApplication.open` and shows an alert when the URL cannot be opened. `onMoreTapped` is no longer invoked.
  - Exposes `updateFavoriteState(_:)` to update the favorite button appearance immediately and refreshes via `favoriteStateProvider` on load and `viewWillAppear`.
  - Exposes `commentsView: UIView?` for injecting a 吐槽 panel from the App target (e.g. `BgmComments.CommentsSectionView`). The detail module does not depend on `BgmComments`; when unset, the 吐槽 tab keeps its placeholder.
  - Exposes `onCommentsViewportChanged: ((UIScrollView) -> Void)?` after scrolling or layout while the injected comments panel is visible. The App target forwards it to the comments panel for automatic pagination.
- `SubjectFavoriteButtonState` / `SubjectFavoriteAccent` — decoupled display model for the favorite action button (`title`, `isFavorited`, `symbolName`, `accent`, plus `.notFavorited`).
- `SubjectDetailPreview` — optional initial header data (`title`, `coverURL`, `airDate`, `ratingScore`, `ratingTotal`) shown while `fetchSubject(id:)` loads.

- `SubjectDetailClient` — fetches subject details, characters and episodes independently.
  - `fetchSubject(id: Int) async throws -> SubjectDetail` — `GET /v0/subjects/{id}`;
    rejects IDs below 1 locally.
  - `fetchCharacters(subjectID: Int) async throws -> [SubjectCharacter]` —
    [`GET /v0/subjects/{subject_id}/characters`](https://bangumi.github.io/api/#/条目/getRelatedCharactersBySubjectId).
    Rejects IDs below 1 locally and returns the entire array in server order.
  - `fetchEpisodes(subjectID: Int, type: Int? = nil, limit: Int = 100, offset: Int = 0) async throws -> SubjectEpisodePage` —
    `GET /v0/episodes` with required `subject_id` and optional `type` filter;
    validates `subjectID >= 1`, `limit` in 1...200, and `offset >= 0` locally.
  - Configurable `baseURL` (default `https://api.bgm.tv`), `userAgent`
    (default `BgmDownloader/1.0 (m20.bgm.downloader.v5; iOS)`), `accessToken`
    (optional; added as `Authorization: Bearer …` when non-empty), and `session`.
  - Throws `SubjectDetailClientError` for invalid parameters, non-200 responses
    and non-HTTP responses. HTTP 400/404 responses with an `ErrorDetail` JSON body
    surface as `.apiError(statusCode:error:)`. Transport and decoding errors propagate unchanged.
- `SubjectCharacter` — `RelatedCharacter` with `id`, `name`, `summary`, raw `type`,
  optional `images`, `relation` and `actors`, plus display helpers `displayName`,
  `trimmedRelation`, `actorDisplayNames`, `primaryActorName`, `subtitleText`
  (`"角色定位 · 声优名"`), `normalizedSummary`, and `characterTypeDisplayName`.
  Missing or null actor lists decode as `[]`.
- `SubjectCharacterActor` — `Person` with `id`, `name`, raw `type`, `career`, optional
  `images`, `shortSummary` and `locked`.
- `SubjectPersonImages` — `large`, `medium`, `small` and `grid` URLs for characters and actors,
  plus `preferredAvatarURL` and `preferredDetailImageURL` (upgrading `http` to `https`).
- `SubjectDetail` — full `Subject` model (`Codable`, `Equatable`, `Sendable`):
  `id`, `type` (raw `Int`), `name`, `nameCn`, `summary`, `series`, `nsfw`,
  `locked`, `date?`, `platform?`, `images`, `infobox?`, `volumes`, `eps`,
  `totalEpisodes`, `rating`, `collection`, `metaTags`, `tags`.
  Helpers: `subjectType` (typed `SubjectType?`), `displayTitle`
  (Chinese title with original-title fallback), `preferredCoverURL`
  (largest cover, upgrades `http` to `https`), `infoboxByKey`.
- `SubjectImages` — `large`, `common`, `medium`, `small`, `grid` cover URLs.
- `SubjectRating` — `rank`, `total`, `count` (score → votes), `score`.
- `SubjectCollection` — `wish`, `collect`, `doing`, `onHold`, `dropped`.
- `SubjectTag` — `name`, `count`, `totalCount`.
- `SubjectInfoboxEntry` — `key` + `value` (`SubjectInfoboxValue`), with
  `SubjectInfoboxValue.keyValues` / `.values` / `.string` cases and the
  `SubjectInfoboxKeyValue` / `SubjectInfoboxValueItem` payload types.
- `SubjectType` — `Int` enum: `book=1`, `anime=2`, `music=3`, `game=4`, `real=6`.
- `SubjectEpisodeType` — `Int` enum (`CaseIterable`) from the API's `EpType`: `mainStory=0`,
  `special=1`, `opening=2`, `ending=3`, `preview=4`, `mad=5`, `other=6`, with
  `shortTitle` and `fullTitle` Chinese labels.
- `SubjectEpisodeAirStatus` — broadcast status enum (`aired`, `airingToday`, `upcoming`),
  computed via `SubjectEpisode.airStatus(relativeTo:calendar:)`.
- `SubjectEpisode` — episode/chapter model (`Codable`, `Equatable`, `Sendable`):
  `id`, `type` (raw `Int`), `name`, `nameCn`, `sort`, `ep?`, `airdate`, `comment`,
  `duration`, `desc`, `disc`, `durationSeconds?`, `subjectID?`, plus display helpers
  `episodeType`, `displayNumber`, `episodeLabel`, `displayTitle`,
  `distinctOriginalTitle`, `formattedDuration`, `normalizedDescription`, and `airStatus(relativeTo:calendar:)`.
- `SubjectEpisodePage` — `Paged[Episode]` result: `total`, `limit`, `offset`,
  `data: [SubjectEpisode]`; tolerates omitted pagination fields (default 0/0/0/[]).
- `SubjectDetailAPIError` / `SubjectDetailAPIErrorDetails` — `ErrorDetail` body
  for 400/404 responses.

## Notes

- The Bangumi API requires a descriptive User-Agent containing an app name and
  version. Pass a custom `userAgent` when distributing.
- Authorization is optional for subject details. NSFW subjects return 404 to
  anonymous clients; supply `accessToken` (from <https://bgm.tv/dev/app>) to view them.
- The endpoint is documented as cached for 300 seconds server-side.
- Episodes are paginated: `limit` must be 1–200 (default 100) and `offset` >= 0
  (default 0). `type` filters chapters (0 本篇, 1 SP, 2 OP, 3 ED, 4 预告, 5 MAD, 6 其他);
  omit it to return all types. `ep` and `sort` are `Double` because the schema
  allows decimals; `ep` is only meaningful for main-story episodes.
- `durationSeconds` is server-parsed from `duration` and may be `0` when the
  duration string cannot be parsed; `subject_id` is optional in the schema.
- Infobox `value` is a union: a plain string, a list of `{k, v}` objects, or a
  list of `{v}` objects. Mixed arrays decode to `.values`, preserving each `v`.
- `date` and `platform` are optional in the schema; they are modeled as `String?`
  even though the schema lists them as optional properties.
- Tabs: `概览` shows the horizontal `角色` carousel (populated from `GET /v0/subjects/{subject_id}/characters` with circular avatars aligned flush to the top edge (`originY = 0`) so the full head remains visible, name, `角色定位 · 声优名` subtitle, and a half-sheet character detail view with top-aligned portrait, metadata, voice actor list, and summary on tap), the expandable summary, plus an episode grid populated from `GET /v0/episodes` (loads all types, displays chapter-type filter chips only when multiple types exist, color-codes tiles by broadcast status — page theme accent color for aired, green for airing today, gray for upcoming/unknown, supports pagination via `加载更多`, and presents a half-sheet with full Chinese/original titles, air date, duration, and description on tap). On iOS 26+, both episode and character half-sheets render with native Liquid Glass when collapsed (`.medium()`) and transition to a solid `.systemBackground` fill when expanded (`.large()`), using `UIColorEffect(color: .systemBackground)` on iOS 26.1+ and translucent `.tertiarySystemFill` cards. `Wiki` renders the infobox entries (`SubjectInfoboxValue` string/key-value/value lists); `统计` shows a vertical bar chart of per-score rating counts (scores 1–10 with yellow bars and count labels, total ratings and rank), site-wide collection counts (wish/collect/doing/on-hold/dropped, horizontal bars), and tag chips (`SubjectTag`, moved here from the old overview tab).
- `吐槽` displays an injected comments panel when the App target supplies `commentsView`; filtering, automatic pagination near the bottom, retry and user-profile links are handled by `BgmComments`. Without injection it keeps the placeholder.
- The favorite button displays the current collection state via `SubjectFavoriteButtonState` / `favoriteStateProvider` and delegates taps to `onFavoriteTapped` (wired to `FavoriteEditorViewController` in the App target). The App target presents `BgmSourceModule.SourceWatchViewController` as a medium/large bottom sheet from `onWatchTapped`, using the loaded subject display title or preview title as the editable search keyword. Source search results expand inline below their source, with the search field pinned to the bottom. Both calendar and favorites detail entry points share this composition. The top-right `...` remains an optional callback pending implementation.

## Validation

Only syntax/file-format validation is performed by default. Building, running,
and test execution require explicit user approval.
