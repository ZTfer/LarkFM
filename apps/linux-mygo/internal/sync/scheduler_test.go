package sync

import (
	"sync/atomic"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

func TestSchedulerSyncNowAndOnDone(t *testing.T) {
	remote := &MockRemote{}
	eng, auth, _ := newTestEngine(t, remote)
	_ = auth
	sched := NewScheduler(eng)

	var done atomic.Int32
	sched.SetOnDone(func(result core.SyncResult) {
		if result.Status != core.SyncSuccess {
			t.Errorf("onDone %#v", result)
		}
		done.Add(1)
	})

	result := sched.SyncNow()
	if result.Status != core.SyncSuccess {
		t.Fatalf("%#v", result)
	}
	if done.Load() != 1 {
		t.Fatalf("onDone calls %d", done.Load())
	}
}

func TestSchedulerNilEngine(t *testing.T) {
	sched := NewScheduler(nil)
	result := sched.SyncNow()
	if result.Status != core.SyncFailed || result.Error != "nil engine" {
		t.Fatalf("%#v", result)
	}
}

func TestSchedulerRequestSyncDebounce(t *testing.T) {
	prev := DebounceInterval
	DebounceInterval = 30 * time.Millisecond
	t.Cleanup(func() { DebounceInterval = prev })

	remote := &MockRemote{}
	eng, _, _ := newTestEngine(t, remote)
	sched := NewScheduler(eng)

	var done atomic.Int32
	sched.SetOnDone(func(core.SyncResult) { done.Add(1) })

	sched.RequestSync()
	sched.RequestSync()
	sched.RequestSync()
	if done.Load() != 0 {
		t.Fatal("debounce should not fire immediately")
	}
	deadline := time.Now().Add(500 * time.Millisecond)
	for done.Load() == 0 && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	if done.Load() != 1 {
		t.Fatalf("expected one debounced sync, got %d", done.Load())
	}
	sched.StopPeriodic()
}

func TestSchedulerStartStopPeriodic(t *testing.T) {
	remote := &MockRemote{}
	eng, _, _ := newTestEngine(t, remote)
	sched := NewScheduler(eng)

	var done atomic.Int32
	sched.SetOnDone(func(core.SyncResult) { done.Add(1) })
	sched.StartPeriodic()
	deadline := time.Now().Add(2 * time.Second)
	for done.Load() == 0 && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	if done.Load() < 1 {
		t.Fatal("StartPeriodic should run immediate sync")
	}
	sched.StopPeriodic()
	n := done.Load()
	time.Sleep(50 * time.Millisecond)
	if done.Load() != n {
		t.Fatalf("sync continued after stop: %d -> %d", n, done.Load())
	}
}
