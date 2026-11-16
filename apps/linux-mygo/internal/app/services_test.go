package app

import (
	"fmt"
	"path/filepath"
	"sync/atomic"
	"testing"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/playback"
)

func TestBootstrapReadyAndReload(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "library.sqlite")
	s := NewServices(WithStorePath(path), WithEngine(playback.NewFakeEngine()))
	defer s.Close()

	s.Bootstrap()
	if s.Phase() != PhaseReady {
		t.Fatalf("phase %s err %s", s.Phase(), s.LastError())
	}
	if s.StageLabel() != "L5" {
		t.Fatalf("stage %s", s.StageLabel())
	}
	if s.Downloads() == nil {
		t.Fatal("nil downloads")
	}
	if s.Playback() == nil {
		t.Fatal("nil playback")
	}

	repo := s.Subscriptions()
	if repo == nil {
		t.Fatal("nil repo")
	}
	if _, err := repo.UpsertFeedAndSubscribe("https://example.com/f", "T", nil); err != nil {
		t.Fatal(err)
	}
	s.Bootstrap()
	if s.SubscriptionCount() != 1 {
		t.Fatalf("count %d", s.SubscriptionCount())
	}
}

func TestBootstrapFailureRetryWithoutDeleting(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "library.sqlite")

	// Seed a real file first.
	seed, err := persistence.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := seed.Subscriptions().UpsertFeedAndSubscribe("https://example.com/f", "T", nil); err != nil {
		t.Fatal(err)
	}
	_ = seed.Close()

	var fail atomic.Bool
	fail.Store(true)
	s := NewServices(
		WithStorePath(path),
		WithEngine(playback.NewFakeEngine()),
		WithStoreOpener(func(p string) (*persistence.Store, error) {
			if fail.Load() {
				return nil, fmt.Errorf("simulated lock")
			}
			return persistence.Open(p)
		}),
	)
	defer s.Close()

	var redraws atomic.Int32
	s.SetRedraw(func() { redraws.Add(1) })

	s.Bootstrap()
	if s.Phase() != PhaseUnavailable {
		t.Fatalf("phase %s", s.Phase())
	}
	if s.LastError() == "" {
		t.Fatal("expected error message")
	}

	fail.Store(false)
	s.Retry()
	if s.Phase() != PhaseReady {
		t.Fatalf("phase %s err %s", s.Phase(), s.LastError())
	}
	if s.SubscriptionCount() != 1 {
		t.Fatalf("data lost; count %d", s.SubscriptionCount())
	}
	if redraws.Load() < 2 {
		t.Fatalf("redraws %d", redraws.Load())
	}
}
