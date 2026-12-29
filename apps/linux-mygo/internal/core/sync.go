package core

import "time"

const (
	SettingLastSyncPrefix = "last_sync_timestamp" // per-user via sync_meta
	TombstoneSubscription = "subscription"
	TombstoneFavorite     = "favorite"
	TombstoneQueue        = "queue"
	SyncMetaLastSync      = "last_sync_timestamp"
	SyncMetaPushedSubs    = "pushed_subscription_ids"
	SyncMetaPushedFavs    = "pushed_favorite_episode_ids"
	SyncMetaPushedQueue   = "pushed_queue_episode_ids"
	SettingLastUserID     = "last_sync_user_id"
)

// SyncResultStatus describes the outcome of a sync cycle.
type SyncResultStatus string

const (
	SyncSuccess    SyncResultStatus = "success"
	SyncPartial    SyncResultStatus = "partial"
	SyncPullFailed SyncResultStatus = "pullFailed"
	SyncSkipped    SyncResultStatus = "skipped"
	SyncFailed     SyncResultStatus = "failed"
)

// SyncResult is the outcome of one sync cycle.
type SyncResult struct {
	Status        SyncResultStatus
	FailedSteps   []string
	CompletedAt   *time.Time
	Error         string
	PushStarted   bool
	PullSince     *time.Time
	StepsExecuted []string
}

func (r SyncResult) CursorAdvanced() bool {
	return r.Status == SyncSuccess
}

// CloudPodcastMap links a local feed to a cloud podcast id.
type CloudPodcastMap struct {
	FeedKey        FeedKey
	CloudPodcastID string
	ItunesID       string
	FeedURL        string
	UpdatedAt      time.Time
}

// CloudEpisodeMap links a local episode to a cloud episode id.
type CloudEpisodeMap struct {
	FeedKey        FeedKey
	EpisodeKey     EpisodeKey
	CloudEpisodeID string
	CloudPodcastID string
	UpdatedAt      time.Time
}

func (m CloudEpisodeMap) CompositeKey() string {
	return m.FeedKey.Raw + "|" + m.EpisodeKey.Raw
}

// CatalogEpisode is episode catalog material for sync merge.
type CatalogEpisode struct {
	FeedKey          FeedKey
	EpisodeKey       EpisodeKey
	Title            string
	GUID             *string
	Link             *string
	EnclosureURL     *string
	PubDate          *time.Time
	DurationMs       *int
	Summary          *string
	Author           *string
	ContentUpdatedAt *time.Time
}

func (e CatalogEpisode) CompositeKey() string {
	return e.FeedKey.Raw + "|" + e.EpisodeKey.Raw
}

// SyncLibrary is the local read/write surface used by sync merge and push.
type SyncLibrary interface {
	LastUserID() (string, error)
	ListSyncHistory() ([]ListeningHistorySnapshot, error)
	ListSubscriptions(includingCancelled bool) ([]SubscriptionSnapshot, error)
	EnsureFeed(canonicalURL, title string, author, summary, artwork *string, updatedAt ...time.Time) (FeedKey, error)
	EnsureActiveSubscription(feedKey FeedKey) error
	CancelSubscription(feedKey FeedKey) error
	UpsertEpisode(ep CatalogEpisode) error
	ListEpisodes(feedKey FeedKey, limit, offset int) ([]EpisodeSnapshot, error)

	ListEpisodeStates() ([]EpisodeStateSnapshot, error)
	FetchEpisodeState(feedKey FeedKey, episodeKey EpisodeKey) (*EpisodeStateSnapshot, error)
	UpsertProgress(snap EpisodeStateSnapshot) error

	ListFavorites() ([]FavoriteSnapshot, error)
	AddFavorite(item FavoriteSnapshot) error
	RemoveFavorite(feedKey FeedKey, episodeKey EpisodeKey) error

	ListQueue() ([]QueueEntrySnapshot, error)
	ReplaceQueue(items []QueueEntrySnapshot) error

	UpsertHistory(item ListeningHistorySnapshot) error
	ClearUserState() error
}

// SyntheticItunesID derives a stable PostgREST conflict key for RSS-only feeds.
func SyntheticItunesID(feedKey FeedKey) string {
	return "fk:" + feedKey.Raw
}

// SyncStore persists cloud maps, tombstones and sync cursor.
type SyncStore interface {
	UpsertPodcastMap(m CloudPodcastMap) error
	FetchPodcastMapByFeed(feedKey FeedKey) (*CloudPodcastMap, error)
	FetchPodcastMapByCloudID(cloudID string) (*CloudPodcastMap, error)
	UpsertEpisodeMap(m CloudEpisodeMap) error
	FetchEpisodeMapByComposite(composite string) (*CloudEpisodeMap, error)
	FetchEpisodeMapByCloudID(cloudID string) (*CloudEpisodeMap, error)

	RecordTombstone(kind, cloudID, userID string) error
	PendingTombstones(kind, userID string) ([]string, error)
	ResolveTombstones(kind, userID string, cloudIDs []string) error
	ClearTombstonesForUser(userID string) error

	GetMeta(userID, key string) (string, bool, error)
	SetMeta(userID, key, value string) error
	ClearMetaForUser(userID string) error
}
