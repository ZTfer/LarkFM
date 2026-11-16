package core

import "time"

// ParsedFeed is the normalized RSS catalog before persistence.
type ParsedFeed struct {
	Title        string
	Link         *string
	Summary      string
	Author       *string
	ArtworkURL   *string
	Episodes     []ParsedEpisode
	SkippedCount int
	FetchedAt    time.Time
}

// ParsedEpisode is one identifiable item from a feed.
type ParsedEpisode struct {
	EpisodeKey   EpisodeKey
	Title        string
	GUID         *string
	Link         *string
	EnclosureURL *string
	PubDate      *time.Time
	DurationMs   *int
	Summary      *string
	Author       *string
}

// EpisodeSnapshot is a persisted episode projection for lists/details.
type EpisodeSnapshot struct {
	FeedKey      FeedKey
	EpisodeKey   EpisodeKey
	Title        string
	PubDate      *time.Time
	DurationMs   *int
	EnclosureURL *string
	Summary      *string
}

// FeedPreview is the add-flow result before confirm (no subscription write).
type FeedPreview struct {
	FeedURL           string
	CanonicalURL      string
	FeedKey           FeedKey
	Parsed            ParsedFeed
	AlreadySubscribed bool
}

// RefreshApplyResult is the outcome of applying a fetched feed to the library.
type RefreshApplyResult struct {
	Subscription          SubscriptionSnapshot
	NewlyInsertedEpisodes []EpisodeSnapshot
}

// DeletePodcastResult summarizes explicit podcast deletion.
type DeletePodcastResult struct {
	FeedKey          FeedKey
	RemovedEpisodes  int
	RemovedDownloads int
}
