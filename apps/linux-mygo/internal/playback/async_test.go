package playback

import (
	"context"
	"path/filepath"
	"testing"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/persistence"
)

func waitStatus(t *testing.T, ctrl *Controller, want core.PlaybackStatus) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if ctrl.Status() == want {
			return
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatalf("status %s want %s err=%q", ctrl.Status(), want, ctrl.LastError())
}

func TestPlayKeepsLatestGeneration(t *testing.T) {
	engine := NewFakeEngine()
	ctrl := NewController(engine, nil)
	a := l3Episode("a")
	b := l3Episode("b")
	_ = ctrl.Play(a)
	_ = ctrl.Play(b)
	waitStatus(t, ctrl, core.PlaybackPlaying)
	cur := ctrl.Current()
	if cur == nil || cur.EpisodeKey.Raw != "b" {
		t.Fatalf("current %#v", cur)
	}
}

func TestOnEndContinuesQueue(t *testing.T) {
	store, err := persistence.Open(filepath.Join(t.TempDir(), "library.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	a := l3Episode("a")
	b := l3Episode("b")
	enc := b.EnclosureURL
	if _, err := store.Queue().AddToEnd(core.QueueEntrySnapshot{
		FeedKey: b.FeedKey, EpisodeKey: b.EpisodeKey, Title: b.Title, EnclosureURL: &enc,
	}); err != nil {
		t.Fatal(err)
	}

	engine := NewFakeEngine()
	ctrl := NewController(engine, store.EpisodeStates())
	ctrl.AttachQueueHistory(store.Queue(), store.History())
	ctrl.SetContinuousPlay(true)

	if err := ctrl.Play(a); err != nil {
		t.Fatal(err)
	}
	waitStatus(t, ctrl, core.PlaybackPlaying)
	engine.FireEnd()
	waitStatus(t, ctrl, core.PlaybackPlaying)
	cur := ctrl.Current()
	if cur == nil || cur.EpisodeKey.Raw != "b" {
		t.Fatalf("current %#v", cur)
	}
}

func TestWarmPrefetch(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()

	a := l3Episode("a")
	b := l3Episode("b")
	enc := b.EnclosureURL
	if _, err := store.Queue().AddToEnd(core.QueueEntrySnapshot{
		FeedKey: b.FeedKey, EpisodeKey: b.EpisodeKey, Title: b.Title, EnclosureURL: &enc,
	}); err != nil {
		t.Fatal(err)
	}

	engine := NewFakeEngine()
	ctrl := NewController(engine, store.EpisodeStates())
	ctrl.AttachQueueHistory(store.Queue(), store.History())
	ctrl.SetContinuousPlay(true)
	_ = ctrl.Play(a)
	waitStatus(t, ctrl, core.PlaybackPlaying)
	deadline := time.Now().Add(time.Second)
	for time.Now().Before(deadline) {
		if engine.WarmURL() == b.EnclosureURL {
			return
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatalf("warm url %q want %q", engine.WarmURL(), b.EnclosureURL)
}

func TestSeekToStartIfPast(t *testing.T) {
	ctrl := NewController(NewFakeEngine(), nil)
	_ = ctrl.Play(l3Episode("a"))
	waitStatus(t, ctrl, core.PlaybackPlaying)
	_ = ctrl.SeekMs(5000)
	if !ctrl.SeekToStartIfPast() {
		t.Fatal("expected seek")
	}
	if ctrl.PositionMs() != 0 {
		t.Fatalf("pos %d", ctrl.PositionMs())
	}
	if ctrl.SeekToStartIfPast() {
		t.Fatal("expected no-op near start")
	}
}

type blockedLoadEngine struct {
	*FakeEngine
	started chan struct{}
	release chan struct{}
}

func (e *blockedLoadEngine) Load(url string) error {
	close(e.started)
	<-e.release
	return e.FakeEngine.Load(url)
}

func TestPauseDuringLoadDoesNotStartPlayback(t *testing.T) {
	engine := &blockedLoadEngine{NewFakeEngine(), make(chan struct{}), make(chan struct{})}
	ctrl := NewController(engine, nil)
	if err := ctrl.Play(l3Episode("slow")); err != nil {
		t.Fatal(err)
	}
	<-engine.started
	if err := ctrl.Pause(); err != nil {
		t.Fatal(err)
	}
	close(engine.release)
	ctrl.loadMu.Lock()
	ctrl.loadMu.Unlock()
	if engine.Playing() || ctrl.Status() != core.PlaybackPaused {
		t.Fatalf("paused load started playing, status %s", ctrl.Status())
	}
}

func TestContinuousPlayLeavesUnplayableEntryInQueue(t *testing.T) {
	store, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	episode := l3Episode("unplayable")
	queue := store.Queue()
	if _, err := queue.AddToEnd(core.QueueEntrySnapshot{
		FeedKey: episode.FeedKey, EpisodeKey: episode.EpisodeKey, Title: episode.Title,
	}); err != nil {
		t.Fatal(err)
	}
	engine := NewFakeEngine()
	ctrl := NewController(engine, nil)
	ctrl.AttachQueueHistory(queue, nil)
	if err := ctrl.Play(l3Episode("playing")); err != nil {
		t.Fatal(err)
	}
	waitStatus(t, ctrl, core.PlaybackPlaying)
	engine.FireEnd()
	waitStatus(t, ctrl, core.PlaybackEnded)
	front, err := queue.PeekFront()
	if err != nil || front == nil || front.EpisodeKey != episode.EpisodeKey {
		t.Fatalf("front = %+v, %v", front, err)
	}
}

type cancellableLoadEngine struct {
	*FakeEngine
	slowURL string
	started chan struct{}
}

func (e *cancellableLoadEngine) load(ctx context.Context, url string) error {
	if url == e.slowURL {
		close(e.started)
		<-ctx.Done()
		return ctx.Err()
	}
	return e.FakeEngine.Load(url)
}

func TestNewPlaybackCancelsOlderLoad(t *testing.T) {
	slow, fast := l3Episode("slow"), l3Episode("fast")
	engine := &cancellableLoadEngine{NewFakeEngine(), slow.PlaybackURL(), make(chan struct{})}
	ctrl := NewController(engine, nil)
	defer ctrl.Close()
	if err := ctrl.Play(slow); err != nil {
		t.Fatal(err)
	}
	select {
	case <-engine.started:
	case <-time.After(time.Second):
		t.Fatal("slow load did not begin")
	}
	if err := ctrl.Play(fast); err != nil {
		t.Fatal(err)
	}
	waitStatus(t, ctrl, core.PlaybackPlaying)
	if current := ctrl.Current(); current == nil || current.EpisodeKey != fast.EpisodeKey {
		t.Fatalf("current episode = %+v", current)
	}
}

type blockedEndQueue struct {
	core.QueueRepository
	entered chan struct{}
	release chan struct{}
}

func (q blockedEndQueue) PeekFront() (*core.QueueEntrySnapshot, error) {
	select {
	case <-q.entered:
	default:
		close(q.entered)
	}
	<-q.release
	return q.QueueRepository.PeekFront()
}

func TestLateEndCannotOverrideManualPlayback(t *testing.T) {
	s, err := persistence.OpenMemory()
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	q := blockedEndQueue{s.Queue(), make(chan struct{}), make(chan struct{})}
	queued := l3Episode("queued")
	_, err = q.AddToEnd(core.QueueEntrySnapshot{FeedKey: queued.FeedKey, EpisodeKey: queued.EpisodeKey, Title: queued.Title, EnclosureURL: &queued.EnclosureURL})
	if err != nil {
		t.Fatal(err)
	}
	ctrl := NewController(NewFakeEngine(), nil)
	ctrl.AttachQueueHistory(q, nil)
	ctrl.SetContinuousPlay(false)
	defer ctrl.Close()
	if err := ctrl.Play(l3Episode("old")); err != nil {
		t.Fatal(err)
	}
	waitStatus(t, ctrl, core.PlaybackPlaying)
	ctrl.loadMu.Lock()
	ctrl.loadMu.Unlock()
	ctrl.SetContinuousPlay(true)
	ended := make(chan struct{})
	go func() { ctrl.HandleEnded(); close(ended) }()
	select {
	case <-q.entered:
	case <-time.After(time.Second):
		t.Fatal("end did not reach queue")
	}
	manual := l3Episode("manual")
	if err := ctrl.Play(manual); err != nil {
		close(q.release)
		t.Fatal(err)
	}
	close(q.release)
	<-ended
	if cur := ctrl.Current(); cur == nil || cur.EpisodeKey != manual.EpisodeKey {
		t.Fatalf("old completion overrode the latest play request: %+v", cur)
	}
	entries, err := q.ListQueue()
	if err != nil || len(entries) != 1 || entries[0].EpisodeKey != queued.EpisodeKey {
		t.Fatalf("stale end consumed the queue: %+v %v", entries, err)
	}
}
