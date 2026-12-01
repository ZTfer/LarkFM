# Sync Contract native-v1 (Flutter-derived)

Behavioral freeze of the existing Flutter `SyncService` / `RemoteSyncDataSource`
semantics for native clients (Linux MyGo L6 and Apple M6). Platforms share tables and
failure rules; local storage schemas remain platform-owned.

**Source of truth for this freeze:** Flutter desktop sync (2026-11), documented in
`docs/debugging/sync_debug_guide.md`.

## Preconditions (`canSync`)

All must hold or the cycle returns `skipped`:

1. Supabase client initialized with non-placeholder URL + anon key
2. Authenticated user session present

## Remote tables

| Table | Role |
|-------|------|
| `profiles` | Ensure row for current user (`_ensureUserProfile`) |
| `podcasts` | Account-owned catalog rows (upsert conflict: `owner_id,itunes_id`) |
| `episodes` | Episode rows (upsert conflict: `sync_identity,podcast_id`) |
| `user_podcast_subscriptions` | Per-user subscriptions (`user_id,podcast_id`) |
| `playback_history` | Progress / history |
| `favorites` | Favorites |
| `queue_items` | Play queue |

Native HTTP clients pull one account snapshot with `native_sync_snapshot(p_since)`. Subscriptions,
favorites, and queue are complete sets captured in the same database statement. Podcasts include
the account's subscriptions and the parents of referenced episodes. Episodes include the rows
referenced by the returned favorites, queue, and history, plus the catalog of newly subscribed
feeds and changed catalog rows from existing subscriptions. Upserts are chunked at 500 rows.

The incremental window uses server observation time (`sync_changed_at`), while conflict resolution
uses the original device content timestamp. The cursor is the last successful server snapshot
time and retains the 2-minute overlap. A missing or malformed snapshot fails the pull.
RSS and enclosure URLs stay in the owning account catalog. Legacy references keep their user
rows and return a catalog alias so clients can rekey known membership and pending deletions before
the merge. The migration copies minimal metadata and withholds legacy URL fields. An existing
device can republish its local URLs. The server derives the conflict identity from the episode GUID,
allowing the matching GUID to rehydrate the account's episode without changing its row ID.

## Cycle order

1. Read `lastSyncTime`; incremental pull window starts at `lastSyncTime - 2 minutes` (cursor overlap)
2. Ensure user profile (failure logged, does not abort)
3. **Pull** (abort push if any pull *request* fails):
   - `pull_podcasts` → `pull_episodes` → `pull_subscriptions` → `pull_playback_history` → `pull_favorites` → `pull_queue_items`
4. **Push** (step failures continue; cursor does not advance):
   - `push_podcasts` → `push_episodes` → `push_subscriptions` → `push_playback_history` → `push_favorites` → `push_queue_items`
5. Advance `lastSyncTime` only when **every** pull, merge, and push step succeeded

### Failure classes

| Class | Behavior |
|-------|----------|
| Pull request failure | Abort cycle; **skip push**; do not advance cursor |
| Pull merge failure | Continue remaining steps; do not advance cursor |
| Push step failure | Continue remaining push steps; do not advance cursor |

## Tombstones

Local deletes of subscriptions / favorites / queue items record cloud ids as
tombstones (scoped by user id). Push applies explicit deletes then resolves
tombstones. Keep unacknowledged tombstones across sign-outs and account switches.
Only mirror remote deletions for items previously observed or successfully pushed.

## Triggers (client)

| Trigger | Behavior |
|---------|----------|
| Login / app start while logged in | Immediate sync + 5-minute periodic timer |
| Playback-related local writes | Debounced sync (10 seconds) |
| Manual | `syncNow()`; no-op if already syncing |
| Account switch | Select the correct user library before syncing. macOS keeps one local library per backend project and user. |
| Logout | Stop periodic sync. macOS switches to its offline library and preserves the account library, cursor and tombstones for re-entry. |

Device preferences (rate, skip, refresh interval, theme-less appearance) are
**not** synced.

## Identity (native clients)

Cloud rows use UUID primary keys. Linux maps:

- podcast ↔ `feed_key` via feed URL / stable feed identity
- episode ↔ `feed_key|episode_key` composite

Maps persist locally; missing map rows are created on successful push/pull.

Apple and Linux store `itunes_id` on the podcast map. New native-originated feeds
use synthetic `itunes_id = fk:<feed_key>` as the PostgREST conflict key. Clients
retain the existing key for mapped rows, including historical Linux `lfm:` keys.

### Episode GUID

Use the first nonempty value after trimming from publisher GUID, episode link,
then enclosure URL. If all three are unavailable, keep the episode local. The
cloud GUID is scoped to `podcast_id`. Use the same value in related payloads
that include `episode_guid`. The local hash is a separate identifier. See
`cases/episode-cloud-guid/expected.json` for shared examples.

## Field map (Flutter `sync_mappers.dart` parity)

Transport on Apple is `[[String:String]]`; JSON arrays (`rss_urls`, `keywords`) are
stringified as JSON text and re-parsed by the HTTP client.

| Table | Push key fields | Conflict / LWW |
|-------|-----------------|----------------|
| `podcasts` | `title`, `author`, `description`, `itunes_id`, `rss_urls`, `last_updated`, `updated_at`, optional artwork | upsert on `owner_id,itunes_id`; merge LWW via `last_updated` (fallback `updated_at`) |
| `episodes` | `title`, `guid`, `podcast_id`, `audio_url`, `duration` (seconds; native clients convert to ms), `pub_date`, `updated_at`, `podcast_itunes_id` | upsert on `sync_identity,podcast_id`; merge LWW via `updated_at` |
| `user_podcast_subscriptions` | `podcast_id`, `subscribed_at` | skip pending tombstones; unsubscribe locals in `last_pushed` but absent from pull |
| `playback_history` | `episode_id`, progress fields (`last_played_position_ms`, `play_progress`, `is_played`, `status`, …), `last_update_time` | LWW via `last_update_time`; Apple also writes `EpisodeState` |
| `favorites` | `episode_id`, `episode_guid` | skip pending deletes; mirror-delete locals whose cloud row id is absent from pull |
| `queue_items` | `episode_id`, `position`, `added_at`, optional podcast itunes/guid | **position local-wins** on update; mirror-delete by cloud row id |

Push filtering uses Flutter `_changedSince`: missing cloud id ⇒ push; else compare
content timestamp to the incremental `since` cursor. Queue pushes the full local order. Preserve the original `added_at` when reordering or resyncing. History deletion uses a newer `last_update_time` and `is_deleted = true`. Subscription push snapshots `last_pushed_subscriptions` after success.

## Cases

See `cases/*/`. Linux and Apple execute them against a mock remote; Flutter is not required to run these files.
