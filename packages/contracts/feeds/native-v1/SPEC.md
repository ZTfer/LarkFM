# Feed Contract native-v1

- Version: `native-v1`
- Status: Frozen for M2-01; extended M2-06 (alias + GUID upgrade rules)
- Consumers: Apple first; Windows/Android must produce identical keys for the same vectors

This contract is platform-agnostic JSON + text. Implementations live in each client; fixtures here are the source of truth.

## 1. Feed URL normalization

Input is a raw user string.

1. Trim leading/trailing Unicode whitespace.
2. Empty after trim → error `empty-url`.
3. If the string has no `://`, prepend `https://`.
4. Parse as a URL with a nonempty host. Failure → `invalid-url`.
5. Scheme must be `http` or `https` (ASCII, case-insensitive). Otherwise → `unsupported-scheme`.
6. Emit a **canonical absolute URL string**:
   - `scheme` lowercase
   - `host` lowercase (IDNA / punycode as produced by the platform URL parser is acceptable if vectors agree)
   - strip URL `fragment`
   - omit default ports: `http` + `80`, `https` + `443`
   - keep non-default ports
   - keep path casing and query string as parsed (do not reorder query items)
   - do **not** treat `http` and `https` as the same feed

## 2. FeedKey

```
FeedKey = lowercase_hex( SHA-256( UTF-8( canonical_absolute_url ) ) )
```

- Always 64 hex characters, no prefix.
- Redirects and publisher moves do **not** change an existing FeedKey; record them as `FeedAlias` pointing at the stable key (alias rules used from M2-06; model may exist earlier).

## 3. Episode identity (within one Feed)

Evaluate in order. First usable source wins. Material is UTF-8; key is SHA-256 lowercase hex of material.

| Priority | Source | Usable when | Material |
|----------|--------|-------------|----------|
| 1 | Publisher GUID | non-empty after trim | `guid` + TAB + trimmed GUID |
| 2 | Item link | absolute http(s) URL after trim | `link` + TAB + normalized absolute link string |
| 3 | Primary enclosure URL | absolute http(s) URL | `enclosure` + TAB + absolute URL |
| 4 | Title + pubDate | non-empty title **and** valid pubDate | `title-date` + TAB + title + TAB + pubDate UTC ISO-8601 |

- Item link normalization lowercases scheme and host, omits the default port,
  decodes percent escapes for unreserved ASCII, and uppercases hex digits in
  remaining escapes. Preserve path casing, query order, and fragment. Keep
  already-persisted identities when an existing episode's link normalizes to
  the same value.
- TAB is U+0009.
- pubDate for material uses UTC with format `YYYY-MM-DDTHH:MM:SSZ` (no fractional seconds in the hash material).
- If no source is usable → episode is `unidentifiable` (fixture may list it under skipped / expected-error at item level). Do **not** invent keys from array index, fetch time, or local autoincrement.
- Enclosure URL query changes (signed URLs) do not redefine identity once a GUID or link was used; update the stored enclosure URL in place (see §11).

## 4. Field normalization (parsed feed)

| Kind | Missing | Present but blank |
|------|---------|-------------------|
| Optional string (author, artwork, …) | `null` | `null` after trim empty |
| Required display string (title) | `""` | `""` |
| Collections (episodes, enclosures) | `[]` | — |
| Invalid pubDate | `null` | keep `fetchedAt` separately; never forge pubDate |
| Duration | integer milliseconds or `null` | — |

Timestamps in JSON fixtures: UTC ISO-8601. Durations and progress: integer milliseconds.

## 5. RSS support

- First version: **RSS 2.0** with a `channel`.
- iTunes and Dublin Core namespaces matched by **URI**, not fixed prefixes:
  - iTunes: `http://www.itunes.com/dtds/podcast-1.0.dtd`
  - Dublin Core: `http://purl.org/dc/elements/1.1/`
- Well-formed HTML, Atom, or non-RSS XML → `unsupported-feed`.
- Broken XML → `malformed-xml`.
- Individual bad items may be skipped with a count; unidentifiable items are skipped and must not be written as unstable rows.

## 6. Fetch bounds (implementations)

- Timeouts, max response bytes, max redirects: required and finite.
- XML external entity resolution: **disabled**.
- These bounds are enforced by clients; fixtures for error cases use local bytes where possible.

## 7. Error codes

| Code | Meaning |
|------|---------|
| `empty-url` | Input empty after trim |
| `unsupported-scheme` | Not http/https |
| `invalid-url` | Cannot parse as URL |
| `unsupported-feed` | Not RSS 2.0 channel (e.g. HTML, Atom) |
| `malformed-xml` | XML parse failure |
| `unidentifiable-episode` | Item-level; not a whole-feed failure |

## 8. Fixture layout

Each case directory under `fixtures/`:

- `meta.json` — `{ "id", "version": "native-v1", "kind": "url" \| "feed" \| "error" }`
- `input.json` and/or `input.xml` / `input.html`
- `expected.json` **or** `expected-error.json`

`expected-error.json`: `{ "code": "<error code>", "message"?: string }`

## 9. Vectors

See `vectors/feed-key.json` and `vectors/episode-key.json` for machine-readable hash inputs and expected keys.

## 10. FeedAlias (redirect / publisher move)

- An existing subscription’s `FeedKey` is stable for the lifetime of that podcast in the library.
- When a fetch finishes at a different normalized absolute URL than the stored fetch URL, record `FeedAlias(aliasURL → feedKey)` for the final URL (and keep the prior URL as an alias if the fetch URL moves).
- Resolving a user-entered or redirected URL: if `aliasURL` matches the normalized input, reuse that `feedKey`; do not create a second podcast.
- Refresh must never change `Subscription.status` (cancelled stays cancelled).

## 11. Episode identity upgrade (GUID later)

When a refresh parses an item that now has a usable GUID:

1. Compute the new GUID-based `EpisodeKey`.
2. If a row with that key already exists in the feed → update fields (including enclosure) and stop.
3. Else collect existing rows in the same feed whose identity source is **not** `guid` and that match the incoming item by **link**, **enclosure stem** (URL without query/fragment), or **title + pubDate** (same hash material as §3).
4. If exactly one candidate matches and the new GUID key is free → migrate that row (and any `EpisodeState` for the old composite key) to the new key.
5. If zero or more than one candidate → do **not** merge; insert the GUID-keyed row if missing (ambiguity preserves both).

Signed enclosure query changes on an already GUID- or link-identified episode only update `enclosureURL`; they do not create a new episode.
