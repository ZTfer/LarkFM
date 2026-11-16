package core

import "time"

// PlaybackStatus is the controller-facing player state.
type PlaybackStatus string

const (
	PlaybackIdle     PlaybackStatus = "idle"
	PlaybackLoading  PlaybackStatus = "loading"
	PlaybackPlaying  PlaybackStatus = "playing"
	PlaybackPaused   PlaybackStatus = "paused"
	PlaybackEnded    PlaybackStatus = "ended"
	PlaybackFailed   PlaybackStatus = "failed"
)

// EpisodePlaybackIdentity is enough to start playback and persist progress.
type EpisodePlaybackIdentity struct {
	FeedKey      FeedKey
	EpisodeKey   EpisodeKey
	Title        string
	PodcastTitle string // show / feed title for Now Playing Artist
	ArtworkURL   string // optional cover for Now Playing
	EnclosureURL string
	DurationMs   *int
	LocalPath    string // optional local file; empty → remote enclosure
}

func (e EpisodePlaybackIdentity) CompositeKey() string {
	return e.FeedKey.Raw + "|" + e.EpisodeKey.Raw
}

func (e EpisodePlaybackIdentity) PlaybackURL() string {
	if e.LocalPath != "" {
		return e.LocalPath
	}
	return e.EnclosureURL
}

// EpisodeStateSnapshot is persisted progress for resume.
type EpisodeStateSnapshot struct {
	FeedKey      FeedKey
	EpisodeKey   EpisodeKey
	PositionMs   int
	DurationMs   *int
	IsCompleted  bool
	LastPlayedAt time.Time
	Title        string
	EnclosureURL *string
}

func (s EpisodeStateSnapshot) CompositeKey() string {
	return s.FeedKey.Raw + "|" + s.EpisodeKey.Raw
}

// EpisodeStateRepository is the progress write/read boundary.
type EpisodeStateRepository interface {
	UpsertProgress(snapshot EpisodeStateSnapshot) error
	FetchState(feedKey FeedKey, episodeKey EpisodeKey) (*EpisodeStateSnapshot, error)
	FetchMostRecentlyPlayed() (*EpisodeStateSnapshot, error)
	MarkCompleted(feedKey FeedKey, episodeKey EpisodeKey) error
	MarkUnplayed(feedKey FeedKey, episodeKey EpisodeKey) error
	DeleteForFeed(feedKey FeedKey) error
}

// PlaybackProgressPolicy matches Apple E1 throttle (5s).
const ProgressThrottle = 5 * time.Second

// ShouldThrottlePersist reports whether a periodic tick should write.
func ShouldThrottlePersist(now time.Time, lastPersistedAt *time.Time) bool {
	if lastPersistedAt == nil {
		return true
	}
	return now.Sub(*lastPersistedAt) >= ProgressThrottle
}
