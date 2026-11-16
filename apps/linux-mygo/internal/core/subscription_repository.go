package core

// SubscriptionRepository is the controlled write/read boundary for
// subscriptions, feed catalog and (from L2) episodes.
type SubscriptionRepository interface {
	UpsertFeedAndSubscribe(canonicalURL, title string, author *string) (SubscriptionSnapshot, error)
	ConfirmSubscribe(canonicalURL string, parsed ParsedFeed, autoEnabled bool, autoLimit AutoDownloadLimit) (SubscriptionSnapshot, error)
	ApplyRefresh(feedKey FeedKey, parsed ParsedFeed, finalCanonicalURL *string) (RefreshApplyResult, error)
	MarkRefreshFailure(feedKey FeedKey, message string) error
	CancelSubscription(feedKey FeedKey) (SubscriptionSnapshot, error)
	Resubscribe(feedKey FeedKey) (SubscriptionSnapshot, error)
	DeletePodcast(feedKey FeedKey) (DeletePodcastResult, error)
	FetchSubscription(feedKey FeedKey) (*SubscriptionSnapshot, error)
	ListSubscriptions(includingCancelled bool) ([]SubscriptionSnapshot, error)
	ListEpisodes(feedKey FeedKey, limit, offset int) ([]EpisodeSnapshot, error)
	UpdateAutoDownload(feedKey FeedKey, enabled bool, limit AutoDownloadLimit) (SubscriptionSnapshot, error)
}
