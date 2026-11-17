package sync

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestHTTPAuthRefreshAndLogout(t *testing.T) {
	var hits []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits = append(hits, r.Method+" "+r.URL.Path+"?"+r.URL.RawQuery)
		switch {
		case strings.Contains(r.URL.RawQuery, "grant_type=password"):
			_ = json.NewEncoder(w).Encode(map[string]any{
				"access_token":  "access-1",
				"refresh_token": "refresh-1",
				"expires_in":    1,
				"user":          map[string]any{"id": "uid-1", "email": "a@b.c"},
			})
		case strings.Contains(r.URL.RawQuery, "grant_type=refresh_token"):
			_ = json.NewEncoder(w).Encode(map[string]any{
				"access_token":  "access-2",
				"refresh_token": "refresh-2",
				"expires_in":    3600,
				"user":          map[string]any{"id": "uid-1", "email": "a@b.c"},
			})
		case r.URL.Path == "/auth/v1/logout":
			if r.Header.Get("Authorization") != "Bearer access-2" && r.Header.Get("Authorization") != "Bearer access-1" {
				http.Error(w, "no token", http.StatusUnauthorized)
				return
			}
			w.WriteHeader(http.StatusNoContent)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()

	store := &FileSessionStore{Path: filepath.Join(t.TempDir(), "s.json")}
	auth := NewHTTPAuth(Config{URL: srv.URL, AnonKey: "anon"}, store)
	auth.client = srv.Client()
	ctx := context.Background()

	sess, err := auth.SignInEmail(ctx, "a@b.c", "pw")
	if err != nil {
		t.Fatal(err)
	}
	// Force near-expiry so EnsureFresh refreshes.
	auth.mu.Lock()
	auth.sess.ExpiresAt = time.Now().UTC().Add(-time.Second)
	auth.mu.Unlock()

	fresh, err := auth.EnsureFresh(ctx)
	if err != nil || fresh == nil || fresh.AccessToken != "access-2" {
		t.Fatalf("%#v %v", fresh, err)
	}
	if err := auth.SignOut(ctx); err != nil {
		t.Fatal(err)
	}
	if auth.Session() != nil {
		t.Fatal("session")
	}
	joined := strings.Join(hits, "|")
	if !strings.Contains(joined, "refresh_token") {
		t.Fatalf("expected refresh, hits=%v", hits)
	}
	if !strings.Contains(joined, "/auth/v1/logout") {
		t.Fatalf("expected logout, hits=%v", hits)
	}
	_ = sess
}
