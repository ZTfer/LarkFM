package sync

import (
	"fmt"
	"sync"
	"time"
)

// MockRemote is an in-memory Remote for contract tests.
type MockRemote struct {
	mu sync.Mutex

	FailPullStep string // e.g. "pull_favorites"

	Podcasts      []map[string]any
	Episodes      []map[string]any
	Subscriptions []map[string]any
	History       []map[string]any
	Favorites     []map[string]any
	Queue         []map[string]any

	DeletedFavorites []string
	PushCalls        []string
	PullCalls        []string
	LastSince        *time.Time
	ProfileEnsured   bool
}

func (m *MockRemote) EnsureProfile(userID, email string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.ProfileEnsured = true
	return nil
}

func (m *MockRemote) notePull(step string, since *time.Time) error {
	m.PullCalls = append(m.PullCalls, step)
	// Only record since when provided; full-table pulls pass nil and must not wipe cursor.
	if since != nil {
		cp := *since
		m.LastSince = &cp
	}
	if m.FailPullStep == step {
		return fmt.Errorf("forced pull failure: %s", step)
	}
	return nil
}

func (m *MockRemote) FetchPodcastsUpdatedAfter(since *time.Time) ([]map[string]any, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.notePull("pull_podcasts", since); err != nil {
		return nil, err
	}
	return append([]map[string]any(nil), m.Podcasts...), nil
}

func (m *MockRemote) FetchEpisodesUpdatedAfter(since *time.Time) ([]map[string]any, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.notePull("pull_episodes", since); err != nil {
		return nil, err
	}
	return append([]map[string]any(nil), m.Episodes...), nil
}

func (m *MockRemote) FetchSubscriptions() ([]map[string]any, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.notePull("pull_subscriptions", nil); err != nil {
		return nil, err
	}
	return append([]map[string]any(nil), m.Subscriptions...), nil
}

func (m *MockRemote) FetchPlaybackHistoryUpdatedAfter(since *time.Time) ([]map[string]any, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.notePull("pull_playback_history", since); err != nil {
		return nil, err
	}
	return append([]map[string]any(nil), m.History...), nil
}

func (m *MockRemote) FetchFavoritesUpdatedAfter(since *time.Time) ([]map[string]any, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.notePull("pull_favorites", since); err != nil {
		return nil, err
	}
	return append([]map[string]any(nil), m.Favorites...), nil
}

func (m *MockRemote) FetchQueueItems() ([]map[string]any, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.notePull("pull_queue_items", nil); err != nil {
		return nil, err
	}
	return append([]map[string]any(nil), m.Queue...), nil
}

func (m *MockRemote) UpsertPodcasts(rows []map[string]any) ([]map[string]any, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.PushCalls = append(m.PushCalls, "push_podcasts")
	return rows, nil
}
func (m *MockRemote) UpsertEpisodes(rows []map[string]any) ([]map[string]any, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.PushCalls = append(m.PushCalls, "push_episodes")
	return rows, nil
}
func (m *MockRemote) UpsertSubscriptions(rows []map[string]any) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.PushCalls = append(m.PushCalls, "push_subscriptions")
	return nil
}
func (m *MockRemote) UpsertPlaybackHistory(rows []map[string]any) ([]map[string]any, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.PushCalls = append(m.PushCalls, "push_playback_history")
	return rows, nil
}
func (m *MockRemote) UpsertFavorites(rows []map[string]any) ([]map[string]any, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.PushCalls = append(m.PushCalls, "push_favorites")
	return rows, nil
}
func (m *MockRemote) UpsertQueueItems(rows []map[string]any) ([]map[string]any, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.PushCalls = append(m.PushCalls, "push_queue_items")
	return rows, nil
}

func (m *MockRemote) DeleteSubscription(id string) error { return nil }
func (m *MockRemote) DeleteFavorite(id string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.DeletedFavorites = append(m.DeletedFavorites, id)
	return nil
}
func (m *MockRemote) DeleteQueueItem(id string) error { return nil }

var _ Remote = (*MockRemote)(nil)
