package sync

import (
	"context"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

func TestFakeAuthLifecycle(t *testing.T) {
	auth := &FakeAuth{}
	if auth.Session() != nil {
		t.Fatal("empty")
	}
	if _, err := auth.SignUpEmail(context.Background(), "x@y.z", "pw"); err != nil {
		t.Fatal(err)
	}
	if auth.Session() == nil {
		t.Fatal("after signup")
	}
	restored, err := auth.Restore()
	if err != nil || restored == nil {
		t.Fatal(err)
	}
	if err := auth.SignOut(context.Background()); err != nil {
		t.Fatal(err)
	}
	if auth.Session() != nil {
		t.Fatal("signed out")
	}
}

func TestEngineLastSyncTime(t *testing.T) {
	eng, auth, store := newTestEngine(t, &MockRemote{})
	uid := auth.Session().UserID
	now := time.Now().UTC().Format(time.RFC3339Nano)
	if err := store.SetMeta(uid, core.SyncMetaLastSync, now); err != nil {
		t.Fatal(err)
	}
	got, err := eng.LastSyncTime()
	if err != nil || got == nil {
		t.Fatalf("%v %v", got, err)
	}
}

func TestNewKeyringSessionStoreConstructs(t *testing.T) {
	store := NewKeyringSessionStore()
	if store == nil || store.Secrets == nil {
		t.Fatal("nil")
	}
}
