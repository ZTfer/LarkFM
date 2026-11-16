package feeds

import (
	"context"
	"fmt"
	"sync"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// RefreshCoordinator merges duplicate in-flight refreshes per feed and
// ignores stale generations when a newer refresh started.
type RefreshCoordinator struct {
	Fetcher *Fetcher
	Repo    core.SubscriptionRepository

	mu       sync.Mutex
	gens     map[string]uint64
	inflight map[string]*refreshCall
}

type refreshCall struct {
	done   chan struct{}
	result core.RefreshApplyResult
	err    error
}

// NewRefreshCoordinator builds a coordinator bound to a repository.
func NewRefreshCoordinator(repo core.SubscriptionRepository, fetcher *Fetcher) *RefreshCoordinator {
	if fetcher == nil {
		fetcher = NewFetcher()
	}
	return &RefreshCoordinator{
		Fetcher:  fetcher,
		Repo:     repo,
		gens:     make(map[string]uint64),
		inflight: make(map[string]*refreshCall),
	}
}

// RefreshOne fetches and applies one subscription. Concurrent callers for the
// same feed share one request. A newer RefreshOne bumps the generation so an
// older apply is skipped.
func (c *RefreshCoordinator) RefreshOne(ctx context.Context, feedKey core.FeedKey) (core.RefreshApplyResult, error) {
	key := feedKey.Raw

	c.mu.Lock()
	c.gens[key]++
	gen := c.gens[key]
	if existing, ok := c.inflight[key]; ok {
		c.mu.Unlock()
		select {
		case <-existing.done:
			return existing.result, existing.err
		case <-ctx.Done():
			return core.RefreshApplyResult{}, ctx.Err()
		}
	}
	call := &refreshCall{done: make(chan struct{})}
	c.inflight[key] = call
	c.mu.Unlock()

	result, err := c.run(ctx, feedKey, gen)

	c.mu.Lock()
	call.result = result
	call.err = err
	delete(c.inflight, key)
	close(call.done)
	c.mu.Unlock()

	return result, err
}

func (c *RefreshCoordinator) run(ctx context.Context, feedKey core.FeedKey, gen uint64) (core.RefreshApplyResult, error) {
	sub, err := c.Repo.FetchSubscription(feedKey)
	if err != nil {
		return core.RefreshApplyResult{}, err
	}
	if sub == nil || sub.Feed == nil {
		return core.RefreshApplyResult{}, fmt.Errorf("subscription not found")
	}
	url := sub.Feed.CanonicalURL

	fetched, err := c.Fetcher.Fetch(ctx, url)
	if err != nil {
		_ = c.Repo.MarkRefreshFailure(feedKey, err.Error())
		return core.RefreshApplyResult{}, err
	}
	parsed, err := ParseRSS(fetched.Body, time.Now().UTC())
	if err != nil {
		_ = c.Repo.MarkRefreshFailure(feedKey, err.Error())
		return core.RefreshApplyResult{}, err
	}

	c.mu.Lock()
	current := c.gens[feedKey.Raw]
	c.mu.Unlock()
	if current != gen {
		return core.RefreshApplyResult{}, nil
	}

	final := fetched.URL
	return c.Repo.ApplyRefresh(feedKey, parsed, &final)
}

// RefreshAll refreshes active subscriptions sequentially; one failure does not stop others.
func (c *RefreshCoordinator) RefreshAll(ctx context.Context) (ok int, fail int) {
	list, err := c.Repo.ListSubscriptions(false)
	if err != nil {
		return 0, 0
	}
	for _, sub := range list {
		if ctx.Err() != nil {
			break
		}
		if _, err := c.RefreshOne(ctx, sub.FeedKey); err != nil {
			fail++
		} else {
			ok++
		}
	}
	return ok, fail
}
