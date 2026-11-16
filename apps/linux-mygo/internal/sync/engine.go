package sync

import (
	"fmt"
	"log"
	"sync"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// Engine runs one Flutter-aligned sync cycle.
type Engine struct {
	mu sync.Mutex

	auth   AuthClient
	remote Remote
	store  core.SyncStore
	merge  MergeHook

	syncing bool
}

// NewEngine builds a sync engine.
func NewEngine(auth AuthClient, remote Remote, store core.SyncStore) *Engine {
	return &Engine{
		auth:   auth,
		remote: remote,
		store:  store,
		merge:  &MapOnlyMerge{Store: store},
	}
}

// Sync runs one cycle. Concurrent calls return skipped.
func (e *Engine) Sync() core.SyncResult {
	e.mu.Lock()
	if e.syncing {
		e.mu.Unlock()
		return core.SyncResult{Status: core.SyncSkipped}
	}
	e.syncing = true
	e.mu.Unlock()
	defer func() {
		e.mu.Lock()
		e.syncing = false
		e.mu.Unlock()
	}()

	if e.auth == nil || !e.auth.Configured() {
		return core.SyncResult{Status: core.SyncSkipped, Error: "supabase not configured"}
	}
	sess := e.auth.Session()
	if sess == nil || sess.UserID == "" {
		log.Printf("[WARNING] Sync skipped: user not authenticated")
		return core.SyncResult{Status: core.SyncSkipped, Error: "user not authenticated"}
	}
	if e.remote == nil || e.store == nil {
		return core.SyncResult{Status: core.SyncFailed, Error: "sync dependencies missing"}
	}

	log.Printf("🔄 [SYNC] Starting sync...")
	result := core.SyncResult{Status: core.SyncSuccess, StepsExecuted: nil}
	_ = e.remote.EnsureProfile(sess.UserID, sess.Email)

	var since *time.Time
	if raw, ok, err := e.store.GetMeta(sess.UserID, core.SyncMetaLastSync); err == nil && ok && raw != "" {
		if t, err := time.Parse(time.RFC3339Nano, raw); err == nil {
			overlap := t.Add(-CursorOverlap)
			since = &overlap
			result.PullSince = &overlap
		} else if t, err := time.Parse(time.RFC3339, raw); err == nil {
			overlap := t.Add(-CursorOverlap)
			since = &overlap
			result.PullSince = &overlap
		}
	}

	pullSteps := []struct {
		name string
		fn   func() error
	}{
		{"pull_podcasts", func() error {
			rows, err := e.remote.FetchPodcastsUpdatedAfter(since)
			if err != nil {
				return err
			}
			if e.merge != nil {
				if err := e.merge.MergePodcasts(rows); err != nil {
					log.Printf("[SYNC] Merge step pull_podcasts failed: %v", err)
					result.FailedSteps = append(result.FailedSteps, "merge_podcasts")
				}
			}
			return nil
		}},
		{"pull_episodes", func() error {
			rows, err := e.remote.FetchEpisodesUpdatedAfter(since)
			if err != nil {
				return err
			}
			if e.merge != nil {
				if err := e.merge.MergeEpisodes(rows); err != nil {
					log.Printf("[SYNC] Merge step pull_episodes failed: %v", err)
					result.FailedSteps = append(result.FailedSteps, "merge_episodes")
				}
			}
			return nil
		}},
		{"pull_subscriptions", func() error {
			rows, err := e.remote.FetchSubscriptions()
			if err != nil {
				return err
			}
			if e.merge != nil {
				if err := e.merge.MergeSubscriptions(rows); err != nil {
					result.FailedSteps = append(result.FailedSteps, "merge_subscriptions")
				}
			}
			return nil
		}},
		{"pull_playback_history", func() error {
			rows, err := e.remote.FetchPlaybackHistoryUpdatedAfter(since)
			if err != nil {
				return err
			}
			if e.merge != nil {
				if err := e.merge.MergePlaybackHistory(rows); err != nil {
					result.FailedSteps = append(result.FailedSteps, "merge_playback_history")
				}
			}
			return nil
		}},
		{"pull_favorites", func() error {
			rows, err := e.remote.FetchFavoritesUpdatedAfter(since)
			if err != nil {
				return err
			}
			if e.merge != nil {
				if err := e.merge.MergeFavorites(rows); err != nil {
					result.FailedSteps = append(result.FailedSteps, "merge_favorites")
				}
			}
			return nil
		}},
		{"pull_queue_items", func() error {
			rows, err := e.remote.FetchQueueItems()
			if err != nil {
				return err
			}
			if e.merge != nil {
				if err := e.merge.MergeQueueItems(rows); err != nil {
					result.FailedSteps = append(result.FailedSteps, "merge_queue_items")
				}
			}
			return nil
		}},
	}

	for _, step := range pullSteps {
		result.StepsExecuted = append(result.StepsExecuted, step.name)
		if err := step.fn(); err != nil {
			log.Printf("[SYNC] Pull step %q failed; aborting pull and push: %v", step.name, err)
			log.Printf("⚠️ [SYNC] Pull failed; skipping push to avoid overwriting cloud data")
			result.Status = core.SyncPullFailed
			result.FailedSteps = append(result.FailedSteps, step.name)
			result.Error = err.Error()
			result.PushStarted = false
			return result
		}
	}

	result.PushStarted = true
	pushSteps := []struct {
		name string
		fn   func() error
	}{
		{"push_podcasts", func() error {
			_, err := e.remote.UpsertPodcasts(nil)
			return err
		}},
		{"push_episodes", func() error {
			_, err := e.remote.UpsertEpisodes(nil)
			return err
		}},
		{"push_subscriptions", func() error {
			if err := e.pushDeletes(core.TombstoneSubscription, sess.UserID, e.remote.DeleteSubscription); err != nil {
				return err
			}
			return e.remote.UpsertSubscriptions(nil)
		}},
		{"push_playback_history", func() error {
			_, err := e.remote.UpsertPlaybackHistory(nil)
			return err
		}},
		{"push_favorites", func() error {
			return e.pushFavorites(sess.UserID)
		}},
		{"push_queue_items", func() error {
			if err := e.pushDeletes(core.TombstoneQueue, sess.UserID, e.remote.DeleteQueueItem); err != nil {
				return err
			}
			_, err := e.remote.UpsertQueueItems(nil)
			return err
		}},
	}

	for _, step := range pushSteps {
		result.StepsExecuted = append(result.StepsExecuted, step.name)
		if err := step.fn(); err != nil {
			log.Printf("[SYNC] Step %q failed, continuing with remaining steps: %v", step.name, err)
			result.FailedSteps = append(result.FailedSteps, step.name)
			result.Status = core.SyncPartial
		}
	}

	if len(result.FailedSteps) == 0 {
		now := time.Now().UTC()
		_ = e.store.SetMeta(sess.UserID, core.SyncMetaLastSync, now.Format(time.RFC3339Nano))
		result.CompletedAt = &now
		result.Status = core.SyncSuccess
		log.Printf("✅ [SYNC] Sync completed at %s", now.Format(time.RFC3339))
	} else {
		result.Status = core.SyncPartial
		log.Printf("⚠️ [SYNC] Sync finished with step failures (%v); lastSyncTime not advanced", result.FailedSteps)
	}
	return result
}

func (e *Engine) pushFavorites(userID string) error {
	if err := e.pushDeletes(core.TombstoneFavorite, userID, e.remote.DeleteFavorite); err != nil {
		return err
	}
	_, err := e.remote.UpsertFavorites(nil)
	return err
}

// LastSyncTime returns the stored cursor for the current user.
func (e *Engine) LastSyncTime() (*time.Time, error) {
	sess := e.auth.Session()
	if sess == nil {
		return nil, nil
	}
	raw, ok, err := e.store.GetMeta(sess.UserID, core.SyncMetaLastSync)
	if err != nil || !ok || raw == "" {
		return nil, err
	}
	t, err := time.Parse(time.RFC3339Nano, raw)
	if err != nil {
		t, err = time.Parse(time.RFC3339, raw)
	}
	if err != nil {
		return nil, err
	}
	return &t, nil
}

// ClearUserSyncState clears tombstones and meta for a user (logout / switch).
func (e *Engine) ClearUserSyncState(userID string) error {
	if e.store == nil || userID == "" {
		return nil
	}
	if err := e.store.ClearTombstonesForUser(userID); err != nil {
		return err
	}
	return e.store.ClearMetaForUser(userID)
}

// RecordFavoriteTombstone records a local favorite delete for push.
func (e *Engine) RecordFavoriteTombstone(cloudEpisodeID string) error {
	sess := e.auth.Session()
	if sess == nil || cloudEpisodeID == "" {
		return fmt.Errorf("not authenticated")
	}
	return e.store.RecordTombstone(core.TombstoneFavorite, cloudEpisodeID, sess.UserID)
}
