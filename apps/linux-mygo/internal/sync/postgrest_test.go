package sync

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

func TestPostgRESTRemoteCRUDAndPaging(t *testing.T) {
	prevPage, prevChunk := PageSize, UpsertChunkSize
	PageSize = 2
	UpsertChunkSize = 2
	t.Cleanup(func() { PageSize, UpsertChunkSize = prevPage, prevChunk })

	var methods []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		methods = append(methods, r.Method+" "+r.URL.Path)
		if r.Header.Get("Authorization") != "Bearer tok" {
			t.Errorf("auth %q", r.Header.Get("Authorization"))
		}
		switch {
		case r.Method == http.MethodGet && strings.Contains(r.URL.Path, "podcasts"):
			cursor := r.URL.Query().Get("id")
			if cursor == "" {
				_ = json.NewEncoder(w).Encode([]map[string]any{{"id": 1}, {"id": 2}})
				return
			}
			if cursor != "gt.2" {
				t.Errorf("unexpected keyset cursor: %s", cursor)
			}
			_ = json.NewEncoder(w).Encode([]map[string]any{{"id": 3}})
		case r.Method == http.MethodPost:
			body, _ := io.ReadAll(r.Body)
			var rows []map[string]any
			_ = json.Unmarshal(body, &rows)
			_ = json.NewEncoder(w).Encode(rows)
		case r.Method == http.MethodDelete:
			w.WriteHeader(http.StatusNoContent)
		default:
			_ = json.NewEncoder(w).Encode([]map[string]any{})
		}
	}))
	defer srv.Close()

	remote := NewPostgRESTRemote(Config{URL: srv.URL, AnonKey: "anon"}, func() (string, string, bool) {
		return "tok", "user-1", true
	})
	remote.client = srv.Client()

	if err := remote.EnsureProfile("user-1", "a@b.c"); err != nil {
		t.Fatal(err)
	}
	since := time.Now().Add(-time.Hour)
	pods, err := remote.FetchPodcastsUpdatedAfter(&since)
	if err != nil || len(pods) != 3 {
		t.Fatalf("pods %v %v", pods, err)
	}
	if _, err := remote.FetchEpisodesUpdatedAfter(nil); err != nil {
		t.Fatal(err)
	}
	if _, err := remote.FetchSubscriptions(); err != nil {
		t.Fatal(err)
	}
	if _, err := remote.FetchPlaybackHistoryUpdatedAfter(&since); err != nil {
		t.Fatal(err)
	}
	if _, err := remote.FetchFavoritesUpdatedAfter(&since); err != nil {
		t.Fatal(err)
	}
	if _, err := remote.FetchQueueItems(); err != nil {
		t.Fatal(err)
	}

	rows := []map[string]any{{"a": 1}, {"a": 2}, {"a": 3}}
	if _, err := remote.UpsertPodcasts(rows); err != nil {
		t.Fatal(err)
	}
	if _, err := remote.UpsertEpisodes(rows); err != nil {
		t.Fatal(err)
	}
	if err := remote.UpsertSubscriptions(rows); err != nil {
		t.Fatal(err)
	}
	if _, err := remote.UpsertPlaybackHistory(rows); err != nil {
		t.Fatal(err)
	}
	if _, err := remote.UpsertFavorites(rows); err != nil {
		t.Fatal(err)
	}
	if _, err := remote.UpsertQueueItems(rows); err != nil {
		t.Fatal(err)
	}
	if out, err := remote.UpsertPodcasts(nil); err != nil || out != nil {
		t.Fatalf("empty upsert %v %v", out, err)
	}
	if err := remote.DeleteSubscription("pod-1"); err != nil {
		t.Fatal(err)
	}
	if err := remote.DeleteFavorite("ep-1"); err != nil {
		t.Fatal(err)
	}
	if err := remote.DeleteQueueItem("ep-1"); err != nil {
		t.Fatal(err)
	}
	if len(methods) < 10 {
		t.Fatalf("methods %v", methods)
	}
}

func TestPostgRESTRemoteAuthAndConfigErrors(t *testing.T) {
	remote := NewPostgRESTRemote(Config{}, nil)
	if err := remote.EnsureProfile("u", "e"); err == nil {
		t.Fatal("expected not configured")
	}
	remote2 := NewPostgRESTRemote(Config{URL: "https://example.com", AnonKey: "k"}, func() (string, string, bool) {
		return "", "", false
	})
	if _, err := remote2.FetchSubscriptions(); err == nil {
		t.Fatal("expected unauthenticated")
	}
}

func TestAccountSnapshotUsesServerCursorAndRemapsPendingDeletes(t *testing.T) {
	snapshotAt := time.Date(2026, 12, 1, 12, 0, 0, 0, time.UTC)
	empty := []map[string]any{}
	deleted := make(chan string, 1)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/rest/v1/profiles":
			_, _ = w.Write([]byte("[]"))
		case "/rest/v1/rpc/native_sync_snapshot":
			var args map[string]string
			if err := json.NewDecoder(r.Body).Decode(&args); err != nil {
				t.Error(err)
			}
			if since := args["p_since"]; since != "" {
				if since != snapshotAt.Add(-CursorOverlap).Format(time.RFC3339Nano) {
					t.Errorf("unexpected cursor %s", since)
				}
				_, _ = w.Write([]byte(`{"snapshot_at":"2026-12-01T12:05:00Z"}`))
				return
			}
			_ = json.NewEncoder(w).Encode(pullSnapshot{
				CapturedAt: snapshotAt, Podcasts: empty,
				Episodes:      []map[string]any{{"id": "new-episode", "legacy_id": "old-episode"}},
				Subscriptions: empty, History: empty, Favorites: empty, Queue: empty,
			})
		case "/rest/v1/favorites":
			if r.Method != http.MethodDelete {
				t.Errorf("unexpected favorites request: %s", r.Method)
				http.Error(w, "unexpected request", http.StatusBadRequest)
				return
			}
			deleted <- r.URL.Query().Get("episode_id")
			w.WriteHeader(http.StatusNoContent)
		default:
			t.Errorf("individual table pull: %s %s", r.Method, r.URL.Path)
			http.Error(w, "unexpected request", http.StatusBadRequest)
		}
	}))
	defer server.Close()

	engine, auth, store := newTestEngine(t, &MockRemote{})
	uid := auth.Session().UserID
	engine.remote = NewPostgRESTRemote(Config{URL: server.URL, AnonKey: "anon"}, func() (string, string, bool) {
		return "token", uid, true
	})
	if err := store.RecordTombstone(core.TombstoneFavorite, "old-episode", uid); err != nil {
		t.Fatal(err)
	}
	if result := engine.Sync(); result.Status != core.SyncSuccess {
		t.Fatalf("sync: %+v", result)
	}
	select {
	case id := <-deleted:
		if id != "eq.new-episode" {
			t.Fatalf("delete used %s", id)
		}
	default:
		t.Fatal("missing delete request")
	}
	if result := engine.Sync(); result.Status != core.SyncPullFailed || result.PushStarted {
		t.Fatalf("accepted incomplete snapshot: %+v", result)
	}
	if last, err := engine.LastSyncTime(); err != nil || last == nil || !last.Equal(snapshotAt) {
		t.Fatalf("cursor: %v, %v", last, err)
	}
}
