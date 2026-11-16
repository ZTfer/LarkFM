package core

// SubscriptionRepository is the controlled write/read boundary for
// subscriptions and feed catalog rows. L1 covers feed + subscription only;
// episodes and refresh arrive in L2.
type SubscriptionRepository interface {
	UpsertFeedAndSubscribe(canonicalURL, title string, author *string) (SubscriptionSnapshot, error)
	FetchSubscription(feedKey FeedKey) (*SubscriptionSnapshot, error)
	ListSubscriptions(includingCancelled bool) ([]SubscriptionSnapshot, error)
	CancelSubscription(feedKey FeedKey) (SubscriptionSnapshot, error)
	Resubscribe(feedKey FeedKey) (SubscriptionSnapshot, error)
}
