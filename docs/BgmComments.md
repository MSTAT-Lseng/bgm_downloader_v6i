# BgmComments

## Status

Data layer and UI implemented. The App target injects the comments panel into the
subject detail screen's 吐槽 tab.

## Responsibility

Fetch and parse Bangumi subject 吐槽 (short comments): username, user ID,
rating, watch status, timestamp, text, likes, like emojis, and comment ID, with
pagination and interest-status filtering.

The Bangumi open API has no comments endpoint (`api.bgm.tv/subject/{id}/comments`
and `v0/subjects/{id}/comments` both return 404), so the client scrapes the
server-rendered page at `https://bgm.tv/subject/{id}/comments`. No login is
required. The reference implementation is the Python scraper and technical
report in `/Users/gmengxin/Downloads/bgm_comments_parser/`.

## Structure

- `Modules/BgmComments/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmComments/Sources/BgmComments/BgmComments.swift` — version marker.
- `Modules/BgmComments/Sources/BgmComments/CommentModels.swift` — `BangumiComment`,
  `CommentPageInfo`, `CommentInterestType`.
- `Modules/BgmComments/Sources/BgmComments/CommentsParser.swift` — pure HTML
  parser (`NSRegularExpression`-based, no external HTML library).
- `Modules/BgmComments/Sources/BgmComments/CommentsClient.swift` — async/await
  fetch client with retries and cross-page deduplication.
- `Modules/BgmComments/Sources/BgmComments/CommentsError.swift` — localized errors.
- `Modules/BgmComments/Sources/BgmComments/CommentsSectionView.swift` — embeddable
  UI panel: one self-sizing vertical stack holding filter chips, comment cards
  and status/load-more footer as one integrated list; scrolls with the host page,
  with automatic load-more near the bottom and error retry.
- `Modules/BgmComments/Sources/BgmComments/CommentCardView.swift` — self-sizing card
  showing user, rating, status, time, text, likes and like-emoji images.
- `Modules/BgmComments/Tests/BgmCommentsTests/` — parser, timestamp and client tests.

## Dependencies

- `BgmCore`
- Foundation / UIKit (no third-party dependencies).

## Public API

- `CommentInterestType` — `all`, `wishes`, `collections`, `doings`, `on_hold`,
  `dropped`.
- `BangumiComment` — one short comment with 14 fields; all values are `Sendable`.
- `CommentPageInfo` — `page` / `totalPages`.
- `CommentPage` — `subjectTitle`, `comments`, `pageInfo`.
- `CommentsParser.parse(_:subjectID:baseURL:page:now:)` — parse one HTML page.
- `CommentsParser.parseTimestamp(_:now:)` — convert a site timestamp string to
  an ISO-8601 local time string, or `nil`.
- `CommentsClient` — `commentsURL(subjectID:page:interestType:)`,
  `fetchPage(...)`, `fetchComments(...)`.
- `CommentInterestType.displayName` — Chinese filter chip label.
- `CommentsSectionView` — `init(subjectID:client:now:)`, `onOpenUserProfile`, and
  `loadMoreIfNeeded(in:)`.
  Inject into a host via a `UIView` reference; the panel self-sizes to its content
  (no inner scroll view) and scrolls together with the host page. It loads on
  first appearance and manages its own filtering and pagination. The host calls
  `loadMoreIfNeeded(in:)` after scrolling or layout while comments are visible.
  The next page loads within 80 pt of the visible bottom, with one request at a
  time. Failures pause automatic loading; retry preserves existing comments and
  requests the failed page again.

## Implementation notes

- The page declares `ISO-8859-1` but returns UTF-8 bytes; the client decodes
  responses explicitly as UTF-8.
- User profile links are absolutized against the configured base URL.
- Comment ID comes from `div.likes_grid@id` (`likes_grid_<id>`).
- Likes are summed from the `data_likes_list` JS object using `JSONSerialization`
  (never executing page scripts); both dict (keyed by emoji) and list shapes are
  accepted, with emojis de-duplicated. When the JS object is absent, visible
  `.num` spans are summed instead.
- Relative timestamps (`35m ago`, `2h 54m ago`, `1d 3h ago`, `just now`) are
  resolved against the supplied `now`; absolute timestamps (`2026-1-20 11:25`)
  are kept in the site-local calendar.
- Pagination reads `( current / total )` from `span.p_edge`; filtered pages fall
  back to the largest `?page=N` link.
- Requests use a custom User-Agent and `Referer: https://bgm.tv/`. Failed
  requests are retried; `fetchComments` stops at the last page or the optional
  page/comment limits and de-duplicates by comment ID.
- The UI is injected into `BgmSubjectDetail` through a `commentsView: UIView?`
  property, so `BgmSubjectDetail` does not depend on `BgmComments`. The App target
  composes both modules, supplies the user-profile open handler, and connects
  `onCommentsViewportChanged` to `loadMoreIfNeeded(in:)`.
- Like-emoji images are loaded from `https://bgm.tv/img/smiles/tv/{id}.gif` and
  cached in memory via `NSCache`.
- Filter chip selection colors inherit the host view's `tintColor` (updating via
  `tintColorDidChange` and `traitCollectionDidChange`) so injected hosts such as
  `BgmSubjectDetail` can theme the bar without a module dependency.

## Validation policy

Only syntax/file-format checks (`swiftc -parse`, `swiftc -typecheck`) are run by
default. Building and running tests require explicit user approval.
