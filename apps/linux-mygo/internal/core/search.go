package core

// SearchHitKind distinguishes podcast vs episode hits.
type SearchHitKind string

const (
	SearchHitPodcast SearchHitKind = "podcast"
	SearchHitEpisode SearchHitKind = "episode"
)

// SearchHit is one local title match.
type SearchHit struct {
	Kind         SearchHitKind
	FeedKey      FeedKey
	EpisodeKey   *EpisodeKey
	Title        string
	Subtitle     *string
	EnclosureURL *string
	DurationMs   *int
}

// SearchResult groups podcast and episode hits.
type SearchResult struct {
	Podcasts []SearchHit
	Episodes []SearchHit
}

// LocalSearcher searches persisted titles.
type LocalSearcher interface {
	Search(query string, limit int) (SearchResult, error)
}
