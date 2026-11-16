package feeds

import (
	"context"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// PreviewService loads a feed for the add flow without writing subscriptions.
type PreviewService struct {
	Fetcher *Fetcher
	Repo    core.SubscriptionRepository
}

// Preview normalizes the URL, fetches, parses, and reports existing subscription.
func (s *PreviewService) Preview(ctx context.Context, rawURL string) (core.FeedPreview, error) {
	key, canonical, err := core.FeedKeyFromRawURL(rawURL)
	if err != nil {
		return core.FeedPreview{}, err
	}
	fetcher := s.Fetcher
	if fetcher == nil {
		fetcher = NewFetcher()
	}
	fetched, err := fetcher.Fetch(ctx, canonical)
	if err != nil {
		return core.FeedPreview{}, err
	}
	// Prefer user-entered canonical for FeedKey stability; finalURL is metadata only for L2.
	parsed, err := ParseRSS(fetched.Body, time.Now().UTC())
	if err != nil {
		return core.FeedPreview{}, err
	}

	already := false
	if s.Repo != nil {
		if existing, err := s.Repo.FetchSubscription(key); err == nil && existing != nil && existing.Status == core.SubscriptionActive {
			already = true
		}
	}

	return core.FeedPreview{
		FeedURL:           rawURL,
		CanonicalURL:      canonical,
		FeedKey:           key,
		Parsed:            parsed,
		AlreadySubscribed: already,
	}, nil
}
