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
| `podcasts` | Catalog rows (upsert conflict: `itunes_id`) |
| `episodes` | Episode rows (upsert conflict: `guid,podcast_id`) |
| `user_podcast_subscriptions` | Per-user subscriptions (`user_id,podcast_id`) |
| `playback_history` | Progress / history |
| `favorites` | Favorites |
| `queue_items` | Play queue |

Paging: fetch pages of 1000; upsert chunks of 500.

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
tombstones. Do not infer deletes by mirroring snapshot diffs alone.

## Triggers (client)

| Trigger | Behavior |
|---------|----------|
| Login / app start while logged in | Immediate sync + 5-minute periodic timer |
| Playback-related local writes | Debounced sync (10 seconds) |
| Manual | `syncNow()`; no-op if already syncing |
| Account switch | Clear previous user's local library user-state + sync meta, then sync |
| Logout | Stop periodic sync; clear that user's `lastSyncTime` + tombstones |

Device preferences (rate, skip, refresh interval, theme-less appearance) are
**not** synced.

## Identity (native clients)

Cloud rows use UUID primary keys. Linux maps:

- podcast ↔ `feed_key` via feed URL / stable feed identity
- episode ↔ `feed_key|episode_key` composite

Maps persist locally; missing map rows are created on successful push/pull.

## Cases

See `cases/*/`. Linux and Apple execute them against a mock remote; Flutter is not required to run these files.
