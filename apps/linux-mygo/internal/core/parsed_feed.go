package core

import (
	"strings"
	"time"
)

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
	FeedKey          FeedKey
	EpisodeKey       EpisodeKey
	Title            string
	GUID             *string
	Link             *string
	PubDate          *time.Time
	DurationMs       *int
	EnclosureURL     *string
	Summary          *string
	ContentUpdatedAt *time.Time
}

// CloudGUID returns the RSS/cloud conflict guid (never the hashed EpisodeKey).
func (e EpisodeSnapshot) CloudGUID() string {
	if g := e.GUID; g != nil {
		if trimmed := strings.TrimSpace(*g); trimmed != "" {
			return trimmed
		}
	}
	if l := e.Link; l != nil && strings.TrimSpace(*l) != "" {
		return strings.TrimSpace(*l)
	}
	if e.EnclosureURL != nil && *e.EnclosureURL != "" {
		return strings.TrimSpace(*e.EnclosureURL)
	}
	return ""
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
