package core

import "time"

const (
	SettingLastSyncPrefix = "last_sync_timestamp" // per-user via sync_meta
	TombstoneSubscription = "subscription"
	TombstoneFavorite     = "favorite"
	TombstoneQueue        = "queue"
	SyncMetaLastSync      = "last_sync_timestamp"
	SyncMetaPushedSubs    = "pushed_subscription_ids"
)

// SyncResultStatus mirrors Flutter SyncResultStatus.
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
	FeedKey         FeedKey
	CloudPodcastID  string
	FeedURL         string
	UpdatedAt       time.Time
}

// CloudEpisodeMap links a local episode to a cloud episode id.
type CloudEpisodeMap struct {
	FeedKey         FeedKey
	EpisodeKey      EpisodeKey
	CloudEpisodeID  string
	CloudPodcastID  string
	UpdatedAt       time.Time
}

func (m CloudEpisodeMap) CompositeKey() string {
	return m.FeedKey.Raw + "|" + m.EpisodeKey.Raw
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
