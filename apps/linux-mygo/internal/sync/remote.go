package sync

import "time"

const CursorOverlap = 2 * time.Minute

// PageSize / UpsertChunkSize are PostgREST paging knobs; tests may shrink them.
var (
	PageSize        = 1000
	UpsertChunkSize = 500
)

// Remote is the PostgREST-facing sync transport (Flutter RemoteSyncDataSource).
type Remote interface {
	EnsureProfile(userID, email string) error

	FetchPodcastsUpdatedAfter(since *time.Time) ([]map[string]any, error)
	FetchEpisodesUpdatedAfter(since *time.Time) ([]map[string]any, error)
	FetchSubscriptions() ([]map[string]any, error)
	FetchPlaybackHistoryUpdatedAfter(since *time.Time) ([]map[string]any, error)
	FetchFavoritesUpdatedAfter(since *time.Time) ([]map[string]any, error)
	FetchQueueItems() ([]map[string]any, error)

	UpsertPodcasts(rows []map[string]any) ([]map[string]any, error)
	UpsertEpisodes(rows []map[string]any) ([]map[string]any, error)
	UpsertSubscriptions(rows []map[string]any) error
	UpsertPlaybackHistory(rows []map[string]any) ([]map[string]any, error)
	UpsertFavorites(rows []map[string]any) ([]map[string]any, error)
	UpsertQueueItems(rows []map[string]any) ([]map[string]any, error)

	DeleteSubscription(podcastCloudID string) error
	DeleteFavorite(episodeCloudID string) error
	DeleteQueueItem(episodeCloudID string) error
}

type snapshotRemote interface {
	fetchSnapshot(since *time.Time) (pullSnapshot, error)
}

type pullSnapshot struct {
	CapturedAt    time.Time        `json:"snapshot_at"`
	Podcasts      []map[string]any `json:"podcasts"`
	Episodes      []map[string]any `json:"episodes"`
	Subscriptions []map[string]any `json:"subscriptions"`
	History       []map[string]any `json:"history"`
	Favorites     []map[string]any `json:"favorites"`
	Queue         []map[string]any `json:"queue"`
}
