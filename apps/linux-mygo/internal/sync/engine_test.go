package sync

import (
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
)

func contractsDir(t *testing.T) string {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	// apps/linux-mygo/internal/sync -> repo root
	root := filepath.Clean(filepath.Join(filepath.Dir(file), "..", "..", "..", ".."))
	return filepath.Join(root, "packages", "contracts", "sync", "native-v1", "cases")
}

func loadExpected(t *testing.T, caseID string) map[string]any {
	t.Helper()
	data, err := os.ReadFile(filepath.Join(contractsDir(t), caseID, "expected.json"))
	if err != nil {
		t.Fatal(err)
	}
	var out map[string]any
	if err := json.Unmarshal(data, &out); err != nil {
		t.Fatal(err)
	}
	return out
}

func newTestEngine(t *testing.T, remote *MockRemote) (*Engine, *FakeAuth, core.SyncStore) {
	t.Helper()
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = store.Close() })
	auth := &FakeAuth{}
	_, _ = auth.SignInEmail(nil, "a@b.c", "x")
	eng := NewEngine(auth, remote, store.Sync(), nil)
	return eng, auth, store.Sync()
}

func TestFirstFullSyncContract(t *testing.T) {
	exp := loadExpected(t, "first-full-sync")
	remote := &MockRemote{}
	eng, _, _ := newTestEngine(t, remote)
	result := eng.Sync()
	if result.Status != core.SyncSuccess || !result.CursorAdvanced() {
		t.Fatalf("%#v", result)
	}
	if !result.PushStarted {
		t.Fatal("push should start")
	}
	wantPull, _ := exp["pullSteps"].([]any)
	for i, step := range wantPull {
		if remote.PullCalls[i] != step.(string) {
			t.Fatalf("pull[%d]=%s want %s", i, remote.PullCalls[i], step)
		}
	}
	wantPush, _ := exp["pushSteps"].([]any)
	for i, step := range wantPush {
		if remote.PushCalls[i] != step.(string) {
			t.Fatalf("push[%d]=%s want %s", i, remote.PushCalls[i], step)
		}
	}
}

func TestIncrementalOverlapContract(t *testing.T) {
	exp := loadExpected(t, "incremental-overlap")
	remote := &MockRemote{}
	eng, auth, store := newTestEngine(t, remote)
	last := time.Date(2026, 1, 1, 12, 0, 0, 0, time.UTC)
	_ = store.SetMeta(auth.Session().UserID, core.SyncMetaLastSync, last.Format(time.RFC3339Nano))
	result := eng.Sync()
	if result.Status != core.SyncSuccess {
		t.Fatalf("%#v", result)
	}
	if remote.LastSince == nil {
		t.Fatal("expected since")
	}
	overlapMin, _ := exp["cursorOverlapMinutes"].(float64)
	want := last.Add(-time.Duration(overlapMin) * time.Minute)
	if !remote.LastSince.Equal(want) {
		t.Fatalf("since %s want %s", remote.LastSince, want)
	}
}

func TestPullFailSkipsPushContract(t *testing.T) {
	exp := loadExpected(t, "pull-fail-skips-push")
	remote := &MockRemote{FailPullStep: "pull_favorites"}
	eng, _, _ := newTestEngine(t, remote)
	result := eng.Sync()
	if result.Status != core.SyncPullFailed {
		t.Fatalf("status %s", result.Status)
	}
	if result.PushStarted || result.CursorAdvanced() {
		t.Fatalf("%#v", result)
	}
	if len(remote.PushCalls) != 0 {
		t.Fatalf("push ran %#v", remote.PushCalls)
	}
	_ = exp
}

func TestTombstoneDeletePropagateContract(t *testing.T) {
	remote := &MockRemote{}
	eng, auth, store := newTestEngine(t, remote)
	_ = store.RecordTombstone(core.TombstoneFavorite, "ep-cloud-1", auth.Session().UserID)
	result := eng.Sync()
	if result.Status != core.SyncSuccess {
		t.Fatalf("%#v", result)
	}
	if len(remote.DeletedFavorites) != 1 || remote.DeletedFavorites[0] != "ep-cloud-1" {
		t.Fatalf("deleted %#v", remote.DeletedFavorites)
	}
	pending, _ := store.PendingTombstones(core.TombstoneFavorite, auth.Session().UserID)
	if len(pending) != 0 {
		t.Fatalf("tombstones left %#v", pending)
	}
}

func TestSkippedWhenLoggedOut(t *testing.T) {
	remote := &MockRemote{}
	store, _ := persistence.OpenMemory()
	defer store.Close()
	auth := &FakeAuth{}
	eng := NewEngine(auth, remote, store.Sync(), nil)
	result := eng.Sync()
	if result.Status != core.SyncSkipped {
		t.Fatalf("%#v", result)
	}
}

func TestConfigPlaceholder(t *testing.T) {
	cfg := Config{URL: "https://your_project.supabase.co", AnonKey: "placeholder"}
	if cfg.IsConfigured() {
		t.Fatal("placeholder should not count as configured")
	}
}
