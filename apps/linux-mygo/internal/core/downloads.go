package core

import "time"

// DownloadJobStatus mirrors Apple DownloadJobStatus.
type DownloadJobStatus string

const (
	DownloadPending     DownloadJobStatus = "pending"
	DownloadDownloading DownloadJobStatus = "downloading"
	DownloadPaused      DownloadJobStatus = "paused"
	DownloadFailed      DownloadJobStatus = "failed"
	DownloadCompleted   DownloadJobStatus = "completed"
)

// DownloadJobSnapshot is one queue task.
type DownloadJobSnapshot struct {
	FeedKey      FeedKey
	EpisodeKey   EpisodeKey
	Title        string
	EnclosureURL string
	Status       DownloadJobStatus
	Progress     float64
	ErrorMessage *string
	UpdatedAt    time.Time
}

func (j DownloadJobSnapshot) CompositeKey() string {
	return j.FeedKey.Raw + "|" + j.EpisodeKey.Raw
}

// DownloadAssetSnapshot is a completed (or invalid) local file record.
type DownloadAssetSnapshot struct {
	FeedKey      FeedKey
	EpisodeKey   EpisodeKey
	Title        string
	EnclosureURL string
	RelativePath *string
	ByteSize     *int64
	IsValid      bool
	UpdatedAt    time.Time
}

func (a DownloadAssetSnapshot) CompositeKey() string {
	return a.FeedKey.Raw + "|" + a.EpisodeKey.Raw
}

// BatchDownloadResult summarizes enqueue outcomes.
type BatchDownloadResult struct {
	Added          int
	AlreadyPresent int
	Failed         int
}

// CleanupScope selects which downloaded files to remove.
type CleanupScope struct {
	Kind       CleanupKind
	FeedKey    FeedKey
	EpisodeKey EpisodeKey
	KeepCount  int
}

// CleanupKind enumerates cleanup scopes.
type CleanupKind string

const (
	CleanupEpisode              CleanupKind = "episode"
	CleanupPodcast              CleanupKind = "podcast"
	CleanupKeepNewest           CleanupKind = "keep_newest"
	CleanupGlobalPlayedDownloads CleanupKind = "global_played"
)

// CleanupEstimate previews a cleanup action.
type CleanupEstimate struct {
	CandidateCount int
	EstimatedBytes int64
	ProtectedCount int
}

// CleanupReport is the outcome of Perform.
type CleanupReport struct {
	RemovedFiles     int
	SkippedProtected int
	FreedBytes       int64
	Failures         []string
}

// DownloadRepository persists jobs and assets.
type DownloadRepository interface {
	ListAssets() ([]DownloadAssetSnapshot, error)
	ListJobs() ([]DownloadJobSnapshot, error)
	FetchAsset(feedKey FeedKey, episodeKey EpisodeKey) (*DownloadAssetSnapshot, error)
	FetchJob(feedKey FeedKey, episodeKey EpisodeKey) (*DownloadJobSnapshot, error)
	UpsertJob(job DownloadJobSnapshot) error
	UpsertAsset(asset DownloadAssetSnapshot) error
	DeleteJob(feedKey FeedKey, episodeKey EpisodeKey) error
	DeleteAsset(feedKey FeedKey, episodeKey EpisodeKey) error
	RemoveAllForFeed(feedKey FeedKey) error
	ListCompletedAssetsByFeed(feedKey FeedKey) ([]DownloadAssetSnapshot, error)
	ListPlayedValidAssets() ([]DownloadAssetSnapshot, error)
}
