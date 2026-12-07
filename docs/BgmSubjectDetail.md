# BgmSubjectDetail

## Status

Data layer implemented (models + network client). No UI; wired into no tab yet.

## Responsibility

Fetches and parses full Bangumi subject details from
`GET /v0/subjects/{subject_id}` (operation `getSubjectById`, schema `Subject`)
based on <https://bangumi.github.io/api/#/>.

## Structure

- `Modules/BgmSubjectDetail/Package.swift` — Swift package manifest (iOS 15+).
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/SubjectModels.swift` — response models and display helpers.
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/SubjectDetailClient.swift` — network client and error types.
- `Modules/BgmSubjectDetail/Sources/BgmSubjectDetail/BgmSubjectDetail.swift` — module version constant.
- `Modules/BgmSubjectDetail/Tests/BgmSubjectDetailTests/` — decoding, client, and error-handling tests.

## Dependencies

- `BgmCore`
- Foundation (including `URLSession`)

## Public API

- `SubjectDetailClient` — fetches subject details.
  - `fetchSubject(id: Int) async throws -> SubjectDetail` — `GET /v0/subjects/{id}`;
    rejects IDs below 1 locally.
  - Configurable `baseURL` (default `https://api.bgm.tv`), `userAgent`
    (default `BgmDownloader/1.0 (m20.bgm.downloader.v5; iOS)`), `accessToken`
    (optional; added as `Authorization: Bearer …` when non-empty), and `session`.
  - Throws `SubjectDetailClientError` for invalid IDs, non-200 responses,
    non-HTTP responses, and decoding failures. 400/404 responses with an
    `ErrorDetail` JSON body surface as `.apiError(statusCode:error:)`.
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
- `SubjectDetailAPIError` / `SubjectDetailAPIErrorDetails` — `ErrorDetail` body
  for 400/404 responses.

## Notes

- The Bangumi API requires a descriptive User-Agent containing an app name and
  version. Pass a custom `userAgent` when distributing.
- Authorization is optional for subject details. NSFW subjects return 404 to
  anonymous clients; supply `accessToken` (from <https://bgm.tv/dev/app>) to view them.
- The endpoint is documented as cached for 300 seconds server-side.
- Infobox `value` is a union: a plain string, a list of `{k, v}` objects, or a
  list of `{v}` objects. Mixed arrays decode to `.values`, preserving each `v`.
- `date` and `platform` are optional in the schema; they are modeled as `String?`
  even though the schema lists them as optional properties.
- Detail-page UI and calendar card navigation are left as `// TODO:` until a
  detail screen exists (outside the confirmed data-layer scope).

## Validation

Only syntax/file-format validation is performed by default. Building, running,
and test execution require explicit user approval.
