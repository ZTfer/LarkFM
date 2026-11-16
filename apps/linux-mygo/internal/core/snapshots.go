package core

import "time"

// SubscriptionStatus is persisted as a stable string.
type SubscriptionStatus string

const (
	SubscriptionActive    SubscriptionStatus = "active"
	SubscriptionCancelled SubscriptionStatus = "cancelled"
)

// AutoDownloadLimit mirrors Apple MVP defaults (1 / 3 / 5).
type AutoDownloadLimit int

const (
	AutoDownloadOne   AutoDownloadLimit = 1
	AutoDownloadThree AutoDownloadLimit = 3
	AutoDownloadFive  AutoDownloadLimit = 5
)

// FeedSnapshot is an immutable catalog projection for UI and use cases.
type FeedSnapshot struct {
	FeedKey      FeedKey
	CanonicalURL string
	Title        string
	Author       *string
	Summary      *string
	ArtworkURL   *string
	UpdatedAt    time.Time
}

// SubscriptionSnapshot joins subscription bookkeeping with optional feed metadata.
type SubscriptionSnapshot struct {
	FeedKey             FeedKey
	Status              SubscriptionStatus
	SubscribedAt        time.Time
	LastRefreshedAt     *time.Time
	LastRefreshError    *string
	AutoDownloadEnabled bool
	AutoDownloadLimit   AutoDownloadLimit
	Feed                *FeedSnapshot
}
