package sync

import (
	"context"
	"fmt"
	"log"
	"sync"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// Engine runs one Flutter-aligned sync cycle.
type Engine struct {
	cycle sync.Mutex

	auth         AuthClient
	remote       Remote
	store        core.SyncStore
	lib          Library
	merge        MergeHook
	episodeGUIDs map[string]string
}

// NewEngine builds a sync engine. lib may be nil for transport-only contract tests.
func NewEngine(auth AuthClient, remote Remote, store core.SyncStore, lib Library) *Engine {
	eng := &Engine{auth: auth, remote: remote, store: store, lib: lib}
	if lib != nil {
		eng.merge = &LibraryMerge{Store: store, Lib: lib}
	} else {
		eng.merge = &MapOnlyMerge{Store: store}
	}
	return eng
}

// Sync runs one cycle. Concurrent calls return skipped.
func (e *Engine) Sync() core.SyncResult {
	if !e.cycle.TryLock() {
		return core.SyncResult{Status: core.SyncSkipped}
	}
	defer e.cycle.Unlock()

	if e.auth == nil || !e.auth.Configured() {
		return core.SyncResult{Status: core.SyncSkipped, Error: "supabase not configured"}
	}
	if _, err := e.auth.EnsureFresh(context.Background()); err != nil {
		log.Printf("[WARNING] Sync token refresh failed: %v", err)
	}
	sess := e.auth.Session()
	if sess == nil || sess.UserID == "" {
		log.Printf("[WARNING] Sync skipped: user not authenticated")
		return core.SyncResult{Status: core.SyncSkipped, Error: "user not authenticated"}
	}
	if e.remote == nil || e.store == nil {
		return core.SyncResult{Status: core.SyncFailed, Error: "sync dependencies missing"}
	}

	cycleStarted := time.Now().UTC()
	e.episodeGUIDs = make(map[string]string)
	log.Printf("🔄 [SYNC] Starting sync...")
	result := core.SyncResult{Status: core.SyncSuccess}
	_ = e.remote.EnsureProfile(sess.UserID, sess.Email)

	var since *time.Time
	if raw, ok, err := e.store.GetMeta(sess.UserID, e.cursorKey()); err == nil && ok && raw != "" {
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

	var snapshot *pullSnapshot
	if remote, ok := e.remote.(snapshotRemote); ok {
		pulled, err := remote.fetchSnapshot(since)
		if err == nil {
			err = e.remapLegacyMembership(pulled, sess.UserID)
		}
		if err != nil {
			return core.SyncResult{Status: core.SyncPullFailed, FailedSteps: []string{"pull_snapshot"},
				StepsExecuted: []string{"pull_snapshot"}, Error: err.Error(), PullSince: since}
		}
		snapshot = &pulled
		cycleStarted = pulled.CapturedAt
	}

	pullSteps := []struct {
		name string
		fn   func() error
	}{
		{"pull_podcasts", func() error {
			var rows []map[string]any
			var err error
			if snapshot == nil {
				rows, err = e.remote.FetchPodcastsUpdatedAfter(since)
			} else {
				rows = snapshot.Podcasts
			}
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
			var rows []map[string]any
			var err error
			if snapshot == nil {
				rows, err = e.remote.FetchEpisodesUpdatedAfter(since)
			} else {
				rows = snapshot.Episodes
			}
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
			var rows []map[string]any
			var err error
			if snapshot == nil {
				rows, err = e.remote.FetchSubscriptions()
			} else {
				rows = snapshot.Subscriptions
			}
			if err != nil {
				return err
			}
			if e.merge != nil {
				if err := e.merge.MergeSubscriptions(rows, sess.UserID); err != nil {
					result.FailedSteps = append(result.FailedSteps, "merge_subscriptions")
				}
			}
			return nil
		}},
		{"pull_playback_history", func() error {
			var rows []map[string]any
			var err error
			if snapshot == nil {
				rows, err = e.remote.FetchPlaybackHistoryUpdatedAfter(since)
			} else {
				rows = snapshot.History
			}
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
			var rows []map[string]any
			var err error
			if snapshot == nil {
				rows, err = e.remote.FetchFavoritesUpdatedAfter(since)
			} else {
				rows = snapshot.Favorites
			}
			if err != nil {
				return err
			}
			if e.merge != nil {
				if err := e.merge.MergeFavorites(rows, sess.UserID); err != nil {
					result.FailedSteps = append(result.FailedSteps, "merge_favorites")
				}
			}
			return nil
		}},
		{"pull_queue_items", func() error {
			var rows []map[string]any
			var err error
			if snapshot == nil {
				rows, err = e.remote.FetchQueueItems()
			} else {
				rows = snapshot.Queue
			}
			if err != nil {
				return err
			}
			if e.merge != nil {
				if err := e.merge.MergeQueueItems(rows, sess.UserID); err != nil {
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
		{"push_podcasts", func() error { return e.pushPodcasts(since) }},
		{"push_episodes", func() error { return e.pushEpisodes(since) }},
		{"push_subscriptions", func() error { return e.pushSubscriptions(sess.UserID) }},
		{"push_playback_history", e.pushPlaybackHistory},
		{"push_favorites", func() error { return e.pushFavorites(sess.UserID) }},
		{"push_queue_items", func() error { return e.pushQueueItems(sess.UserID) }},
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
		if err := e.store.SetMeta(sess.UserID, e.cursorKey(), cycleStarted.Format(time.RFC3339Nano)); err != nil {
			result.FailedSteps = append(result.FailedSteps, "save_cursor")
			result.Error = err.Error()
			result.Status = core.SyncPartial
			return result
		}
		result.CompletedAt = &now
		result.Status = core.SyncSuccess
		log.Printf("✅ [SYNC] Sync completed at %s", now.Format(time.RFC3339))
	} else {
		result.Status = core.SyncPartial
		log.Printf("⚠️ [SYNC] Sync finished with step failures (%v); lastSyncTime not advanced", result.FailedSteps)
	}
	return result
}

// WithLocalMutation lets multi-table user changes commit between sync cycles.
func (e *Engine) WithLocalMutation(work func() error) error {
	e.cycle.Lock()
	defer e.cycle.Unlock()
	return work()
}

func (e *Engine) cursorKey() string {
	if _, ok := e.remote.(snapshotRemote); ok {
		return "native_snapshot_timestamp"
	}
	return core.SyncMetaLastSync
}

// LastSyncTime returns the stored cursor for the current user.
func (e *Engine) LastSyncTime() (*time.Time, error) {
	sess := e.auth.Session()
	if sess == nil {
		return nil, nil
	}
	raw, ok, err := e.store.GetMeta(sess.UserID, e.cursorKey())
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

// ClearUserLibraryState wipes local user-scoped library rows (account switch).
func (e *Engine) ClearUserLibraryState() error {
	if e.lib == nil {
		return nil
	}
	return e.lib.ClearUserState()
}

// RecordFavoriteTombstone records a local favorite delete for push.
func (e *Engine) RecordFavoriteTombstone(cloudEpisodeID string) error {
	sess := e.auth.Session()
	if sess == nil || cloudEpisodeID == "" {
		return fmt.Errorf("not authenticated")
	}
	return e.store.RecordTombstone(core.TombstoneFavorite, cloudEpisodeID, sess.UserID)
}
