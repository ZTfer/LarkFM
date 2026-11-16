package core

import "time"

// QueueEntrySnapshot is one row in the play queue.
type QueueEntrySnapshot struct {
	FeedKey      FeedKey
	EpisodeKey   EpisodeKey
	Title        string
	EnclosureURL *string
	DurationMs   *int
	SortIndex    int
}

func (e QueueEntrySnapshot) CompositeKey() string {
	return e.FeedKey.Raw + "|" + e.EpisodeKey.Raw
}

func (e QueueEntrySnapshot) PlaybackIdentity() (EpisodePlaybackIdentity, bool) {
	if e.EnclosureURL == nil || *e.EnclosureURL == "" {
		return EpisodePlaybackIdentity{}, false
	}
	return EpisodePlaybackIdentity{
		FeedKey:      e.FeedKey,
		EpisodeKey:   e.EpisodeKey,
		Title:        e.Title,
		EnclosureURL: *e.EnclosureURL,
		DurationMs:   e.DurationMs,
	}, true
}

// QueueInsertResult reports whether a queue write inserted a new row.
type QueueInsertResult string

const (
	QueueInserted       QueueInsertResult = "inserted"
	QueueAlreadyQueued  QueueInsertResult = "already_queued"
)

// QueueRepository is the play-queue boundary.
type QueueRepository interface {
	ListQueue() ([]QueueEntrySnapshot, error)
	PlayNext(entry QueueEntrySnapshot) (QueueInsertResult, error)
	AddToEnd(entry QueueEntrySnapshot) (QueueInsertResult, error)
	Remove(feedKey FeedKey, episodeKey EpisodeKey) error
	Move(from, to int) error
	PeekFront() (*QueueEntrySnapshot, error)
	DequeueFront() (*QueueEntrySnapshot, error)
	RemoveAllForFeed(feedKey FeedKey) error
}

// FavoriteSnapshot is a favorited episode.
type FavoriteSnapshot struct {
	FeedKey      FeedKey
	EpisodeKey   EpisodeKey
	Title        string
	EnclosureURL *string
	DurationMs   *int
	FavoritedAt  time.Time
}

func (f FavoriteSnapshot) CompositeKey() string {
	return f.FeedKey.Raw + "|" + f.EpisodeKey.Raw
}

// FavoriteRepository stores favorites.
type FavoriteRepository interface {
	ListFavorites() ([]FavoriteSnapshot, error)
	IsFavorite(feedKey FeedKey, episodeKey EpisodeKey) (bool, error)
	AddFavorite(item FavoriteSnapshot) error
	RemoveFavorite(feedKey FeedKey, episodeKey EpisodeKey) error
	RemoveAllForFeed(feedKey FeedKey) error
}

// ListeningHistorySnapshot is a recently listened episode row.
type ListeningHistorySnapshot struct {
	FeedKey       FeedKey
	EpisodeKey    EpisodeKey
	Title         string
	EnclosureURL  *string
	DurationMs    *int
	LastListenedAt time.Time
}

func (h ListeningHistorySnapshot) CompositeKey() string {
	return h.FeedKey.Raw + "|" + h.EpisodeKey.Raw
}

// ListeningHistoryRepository stores listening history (progress stays in episode_states).
type ListeningHistoryRepository interface {
	ListHistory(limit int) ([]ListeningHistorySnapshot, error)
	UpsertHistory(item ListeningHistorySnapshot) error
	ClearHistory() error
	RemoveAllForFeed(feedKey FeedKey) error
}

// SettingsRepository is a tiny key/value store for playback prefs.
type SettingsRepository interface {
	Get(key string) (string, bool, error)
	Set(key string, value string) error
}

const (
	SettingContinuousPlay = "continuous_play"
)
