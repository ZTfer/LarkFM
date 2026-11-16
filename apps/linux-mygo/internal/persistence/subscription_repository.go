package persistence

import (
	"database/sql"
	"fmt"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

type subscriptionRepository struct {
	db *sql.DB
}

func (r *subscriptionRepository) UpsertFeedAndSubscribe(canonicalURL, title string, author *string) (core.SubscriptionSnapshot, error) {
	key := core.FeedKeyFromCanonical(canonicalURL)
	now := time.Now().UTC()

	tx, err := r.db.Begin()
	if err != nil {
		return core.SubscriptionSnapshot{}, err
	}
	defer func() { _ = tx.Rollback() }()

	_, err = tx.Exec(`
INSERT INTO feeds(feed_key, canonical_url, title, author, summary, artwork_url, updated_at)
VALUES (?, ?, ?, ?, NULL, NULL, ?)
ON CONFLICT(feed_key) DO UPDATE SET
	canonical_url = excluded.canonical_url,
	title = excluded.title,
	author = excluded.author,
	updated_at = excluded.updated_at
`, key.Raw, canonicalURL, title, nullString(author), now.Format(time.RFC3339Nano))
	if err != nil {
		return core.SubscriptionSnapshot{}, err
	}

	_, err = tx.Exec(`
INSERT INTO subscriptions(
	feed_key, status, subscribed_at, last_refreshed_at, last_refresh_error,
	auto_download_enabled, auto_download_limit
) VALUES (?, ?, ?, NULL, NULL, 0, ?)
ON CONFLICT(feed_key) DO UPDATE SET
	status = excluded.status,
	subscribed_at = CASE
		WHEN subscriptions.status = 'cancelled' THEN excluded.subscribed_at
		ELSE subscriptions.subscribed_at
	END,
	last_refresh_error = NULL
`, key.Raw, string(core.SubscriptionActive), now.Format(time.RFC3339Nano), int(core.AutoDownloadOne))
	if err != nil {
		return core.SubscriptionSnapshot{}, err
	}

	if err := tx.Commit(); err != nil {
		return core.SubscriptionSnapshot{}, err
	}
	snap, err := r.FetchSubscription(key)
	if err != nil {
		return core.SubscriptionSnapshot{}, err
	}
	if snap == nil {
		return core.SubscriptionSnapshot{}, fmt.Errorf("subscription missing after upsert")
	}
	return *snap, nil
}

func (r *subscriptionRepository) FetchSubscription(feedKey core.FeedKey) (*core.SubscriptionSnapshot, error) {
	rows, err := r.querySubscriptions(`s.feed_key = ?`, feedKey.Raw)
	if err != nil {
		return nil, err
	}
	if len(rows) == 0 {
		return nil, nil
	}
	return &rows[0], nil
}

func (r *subscriptionRepository) ListSubscriptions(includingCancelled bool) ([]core.SubscriptionSnapshot, error) {
	if includingCancelled {
		return r.querySubscriptions(`1 = 1`)
	}
	return r.querySubscriptions(`s.status = ?`, string(core.SubscriptionActive))
}

func (r *subscriptionRepository) CancelSubscription(feedKey core.FeedKey) (core.SubscriptionSnapshot, error) {
	return r.setStatus(feedKey, core.SubscriptionCancelled)
}

func (r *subscriptionRepository) Resubscribe(feedKey core.FeedKey) (core.SubscriptionSnapshot, error) {
	return r.setStatus(feedKey, core.SubscriptionActive)
}

func (r *subscriptionRepository) setStatus(feedKey core.FeedKey, status core.SubscriptionStatus) (core.SubscriptionSnapshot, error) {
	res, err := r.db.Exec(`UPDATE subscriptions SET status = ?, last_refresh_error = NULL WHERE feed_key = ?`, string(status), feedKey.Raw)
	if err != nil {
		return core.SubscriptionSnapshot{}, err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return core.SubscriptionSnapshot{}, err
	}
	if n == 0 {
		return core.SubscriptionSnapshot{}, fmt.Errorf("subscription not found: %s", feedKey.Raw)
	}
	snap, err := r.FetchSubscription(feedKey)
	if err != nil {
		return core.SubscriptionSnapshot{}, err
	}
	if snap == nil {
		return core.SubscriptionSnapshot{}, fmt.Errorf("subscription not found: %s", feedKey.Raw)
	}
	return *snap, nil
}

func (r *subscriptionRepository) querySubscriptions(where string, args ...any) ([]core.SubscriptionSnapshot, error) {
	q := `
SELECT
	s.feed_key, s.status, s.subscribed_at, s.last_refreshed_at, s.last_refresh_error,
	s.auto_download_enabled, s.auto_download_limit,
	f.canonical_url, f.title, f.author, f.summary, f.artwork_url, f.updated_at
FROM subscriptions s
JOIN feeds f ON f.feed_key = s.feed_key
WHERE ` + where + `
ORDER BY s.subscribed_at DESC`

	rows, err := r.db.Query(q, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var out []core.SubscriptionSnapshot
	for rows.Next() {
		var (
			feedKey, status, subscribedAt, canonical, title, updatedAt string
			lastRefreshed, lastErr, author, summary, artwork           sql.NullString
			autoEnabled                                                int
			autoLimit                                                  int
		)
		if err := rows.Scan(
			&feedKey, &status, &subscribedAt, &lastRefreshed, &lastErr,
			&autoEnabled, &autoLimit,
			&canonical, &title, &author, &summary, &artwork, &updatedAt,
		); err != nil {
			return nil, err
		}
		subAt, err := time.Parse(time.RFC3339Nano, subscribedAt)
		if err != nil {
			subAt, err = time.Parse(time.RFC3339, subscribedAt)
			if err != nil {
				return nil, err
			}
		}
		updAt, err := time.Parse(time.RFC3339Nano, updatedAt)
		if err != nil {
			updAt, err = time.Parse(time.RFC3339, updatedAt)
			if err != nil {
				return nil, err
			}
		}
		feed := &core.FeedSnapshot{
			FeedKey:      core.FeedKey{Raw: feedKey},
			CanonicalURL: canonical,
			Title:        title,
			Author:       nullStringPtr(author),
			Summary:      nullStringPtr(summary),
			ArtworkURL:   nullStringPtr(artwork),
			UpdatedAt:    updAt,
		}
		snap := core.SubscriptionSnapshot{
			FeedKey:             core.FeedKey{Raw: feedKey},
			Status:              core.SubscriptionStatus(status),
			SubscribedAt:        subAt,
			LastRefreshedAt:     nullTimePtr(lastRefreshed),
			LastRefreshError:    nullStringPtr(lastErr),
			AutoDownloadEnabled: autoEnabled != 0,
			AutoDownloadLimit:   core.AutoDownloadLimit(autoLimit),
			Feed:                feed,
		}
		out = append(out, snap)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}

func nullString(v *string) any {
	if v == nil {
		return nil
	}
	return *v
}

func nullStringPtr(v sql.NullString) *string {
	if !v.Valid {
		return nil
	}
	s := v.String
	return &s
}

func nullTimePtr(v sql.NullString) *time.Time {
	if !v.Valid || v.String == "" {
		return nil
	}
	t, err := time.Parse(time.RFC3339Nano, v.String)
	if err != nil {
		t, err = time.Parse(time.RFC3339, v.String)
		if err != nil {
			return nil
		}
	}
	return &t
}

// Ensure interface compliance.
var _ core.SubscriptionRepository = (*subscriptionRepository)(nil)
