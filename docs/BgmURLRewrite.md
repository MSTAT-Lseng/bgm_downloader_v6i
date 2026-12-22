# BgmURLRewrite

## Status

Implemented and wired into the Settings tab (`杂项` -> `URL 重写`), the App target's
`URLRewriteCenter` hook, and `BgmImportExport`.

## Responsibility

Stores ordered URL rewrite rules, matches outgoing non-WebView URLs against them
without issuing network requests, and provides the management list and add/edit
sheet UI.

## Matching semantics

- Rules are evaluated in stored array order; the first matching rule wins and stops
  further evaluation.
- Rules whose trimmed `replacementURL` is empty are skipped so later rules can match.
- Only the first `NSRegularExpression` match in `url.absoluteString` is replaced;
  replacement templates support `$1`-style capture group references via
  `NSRegularExpression.replacementString(for:in:offset:template:)`.
- Uncompilable regex patterns are skipped and cached as invalid.
- If a matching rule produces an invalid or schemeless URL, a warning is logged and
  the original URL is returned (matching still stops).
- Only the initial request URL passed to `URLRewriteCenter.rewrite(_:)` is rewritten;
  HTTP redirects followed internally by `URLSession` are not intercepted. WebView
  requests and `UIApplication.shared.open` are excluded.

## Built-in rule synchronization

On store initialization, bundled definitions in `URLRewriteBuiltInRules.all` are synced:

- Stored built-in rules whose names are no longer in the bundled list are removed.
- Existing built-in rules are overwritten (pattern, replacement, and version) in place
  when the bundled `version` is strictly greater than the stored `version`.
- A user rule colliding by name with a bundled rule is converted in place to the
  built-in rule.
- Newly added built-in rules are inserted as a block at index 0 in definition order.

Built-in rules cannot be deleted, and their `name`, `originalURLPattern`, and `version`
are locked; users may freely edit `replacementURL` (including clearing it to empty).

## Import rules

- Imported `id` and `isBuiltIn` values are ignored.
- Invalid entries (empty name/pattern, uncompilable regex, negative version, or
  duplicate name within the batch after the first) are counted as `invalid`.
- Unknown names are inserted as a block at index 0 in archive order.
- Existing built-in rules are skipped.
- Existing user rules are updated in place only when `imported.version > local.version`.

## Storage

Rules are persisted as a JSON array with ISO-8601 dates at
`<Application Support>/BgmDownloader/url-rewrite-rules.json`. If decoding fails at
startup, the file is moved to `url-rewrite-rules.corrupt-<timestamp>.json` and the
store starts empty before syncing built-in rules.

## Public API

- `URLRewriteRule`, `URLRewriteBuiltInRule`, `URLRewriteBuiltInRules`
- `URLRewriteEngine.rewrite(_:rules:regex:)`
- `URLRewriteStore` (`URLRewriting`, thread-safe via `NSLock`, `shared`,
  `didChangeNotification`, `listRules`, `addRule`, `updateRule`, `deleteRule`,
  `moveRule`, `importRules`, `rewrittenURL`)
- `URLRewriteImportSummary`, `URLRewriteStoreError`
- `URLRewriteListViewController(store:)`

## Dependencies

- `BgmCore`
- `BgmLogger`
- Foundation / UIKit

## Validation Policy

Only syntax/file-format checks are performed by default. Building, running, and test
execution require explicit user approval.
