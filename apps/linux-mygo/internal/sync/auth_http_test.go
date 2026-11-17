package sync

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/platform"
)

func TestFileSessionStoreRoundTripAndClear(t *testing.T) {
	path := filepath.Join(t.TempDir(), "sess.json")
	store := &FileSessionStore{Path: path}
	sess := Session{UserID: "u1", Email: "a@b.c", AccessToken: "tok", RefreshToken: "ref"}
	if err := store.Save(sess); err != nil {
		t.Fatal(err)
	}
	got, err := store.Load()
	if err != nil || got == nil || got.UserID != "u1" || got.AccessToken != "tok" {
		t.Fatalf("%#v %v", got, err)
	}
	if err := store.Clear(); err != nil {
		t.Fatal(err)
	}
	again, err := store.Load()
	if err != nil || again != nil {
		t.Fatalf("%#v %v", again, err)
	}
	if err := store.Clear(); err != nil {
		t.Fatal(err)
	}
}

func TestHTTPAuthSignInSignUpRestoreSignOut(t *testing.T) {
	var hits []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits = append(hits, r.URL.Path+"?"+r.URL.RawQuery)
		if r.Header.Get("apikey") == "" {
			t.Error("missing apikey")
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"access_token":  "access",
			"refresh_token": "refresh",
			"expires_in":    3600,
			"user":          map[string]any{"id": "uid-1", "email": "a@b.c"},
		})
	}))
	defer srv.Close()

	store := &FileSessionStore{Path: filepath.Join(t.TempDir(), "s.json")}
	auth := NewHTTPAuth(Config{URL: srv.URL, AnonKey: "anon-key"}, store)
	auth.client = srv.Client()

	if !auth.Configured() {
		t.Fatal("configured")
	}
	ctx := context.Background()
	sess, err := auth.SignInEmail(ctx, "a@b.c", "pw")
	if err != nil || sess.AccessToken != "access" || sess.UserID != "uid-1" {
		t.Fatalf("%#v %v", sess, err)
	}
	if auth.Session() == nil || auth.Session().Email != "a@b.c" {
		t.Fatal("session")
	}
	if _, err := auth.SignUpEmail(ctx, "a@b.c", "pw"); err != nil {
		t.Fatal(err)
	}

	auth2 := NewHTTPAuth(Config{URL: srv.URL, AnonKey: "anon-key"}, store)
	auth2.client = srv.Client()
	restored, err := auth2.Restore()
	if err != nil || restored == nil || restored.AccessToken != "access" {
		t.Fatalf("restore %#v %v", restored, err)
	}
	if err := auth2.SignOut(ctx); err != nil {
		t.Fatal(err)
	}
	if auth2.Session() != nil {
		t.Fatal("cleared session")
	}
	if got, _ := store.Load(); got != nil {
		t.Fatal("store cleared")
	}
	if len(hits) < 2 {
		t.Fatalf("hits %v", hits)
	}
}

func TestHTTPAuthNotConfiguredAndHTTPError(t *testing.T) {
	auth := NewHTTPAuth(Config{}, nil)
	if _, err := auth.SignInEmail(context.Background(), "a", "b"); err == nil {
		t.Fatal("expected not configured")
	}

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, "nope", http.StatusUnauthorized)
	}))
	defer srv.Close()
	auth2 := NewHTTPAuth(Config{URL: srv.URL + "/", AnonKey: "k"}, nil)
	auth2.client = srv.Client()
	if _, err := auth2.SignInEmail(context.Background(), "a", "b"); err == nil {
		t.Fatal("expected http error")
	}
}

func TestKeyringSessionStoreWithFileSecrets(t *testing.T) {
	secrets := &memSecretStore{data: map[string]string{}}
	store := &KeyringSessionStore{Secrets: secrets}
	sess := Session{UserID: "u", Email: "e@x", AccessToken: "t"}
	if err := store.Save(sess); err != nil {
		t.Fatal(err)
	}
	got, err := store.Load()
	if err != nil || got == nil || got.UserID != "u" {
		t.Fatalf("%#v %v", got, err)
	}
	if err := store.Clear(); err != nil {
		t.Fatal(err)
	}
	again, err := store.Load()
	if err != nil || again != nil {
		t.Fatalf("%#v %v", again, err)
	}
	// missing secret → nil session
	empty := &KeyringSessionStore{Secrets: &memSecretStore{data: map[string]string{}}}
	miss, err := empty.Load()
	if err != nil || miss != nil {
		t.Fatalf("%#v %v", miss, err)
	}
}

type memSecretStore struct {
	data map[string]string
}

func (m *memSecretStore) Set(account, secret string) error {
	m.data[account] = secret
	return nil
}

func (m *memSecretStore) Get(account string) (string, error) {
	v, ok := m.data[account]
	if !ok {
		return "", platform.ErrSecretNotFound
	}
	return v, nil
}

func (m *memSecretStore) Delete(account string) error {
	delete(m.data, account)
	return nil
}
