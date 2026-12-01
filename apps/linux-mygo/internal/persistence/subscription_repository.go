package persistence

import (
	"database/sql"
	"fmt"
	"slices"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

type subscriptionRepository struct {
	db *sql.DB
}

func (r *subscriptionRepository) UpsertFeedAndSubscribe(canonicalURL, title string, author *string) (core.SubscriptionSnapshot, error) {
	parsed := core.ParsedFeed{Title: title, Author: author, FetchedAt: time.Now().UTC()}
	return r.ConfirmSubscribe(canonicalURL, parsed, false, core.AutoDownloadOne)
}

func (r *subscriptionRepository) ConfirmSubscribe(canonicalURL string, parsed core.ParsedFeed, autoEnabled bool, autoLimit core.AutoDownloadLimit) (core.SubscriptionSnapshot, error) {
	key := core.FeedKeyFromCanonical(canonicalURL)
	now := time.Now().UTC()
	autoLimit = core.NormalizeAutoDownloadLimit(int(autoLimit))
	autoInt := 0
	if autoEnabled {
		autoInt = 1
	}

	tx, err := r.db.Begin()
	if err != nil {
		return core.SubscriptionSnapshot{}, err
	}
	defer func() { _ = tx.Rollback() }()

	if err := upsertFeedTx(tx, key, canonicalURL, parsed, now); err != nil {
		return core.SubscriptionSnapshot{}, err
	}
	_, err = tx.Exec(`
INSERT INTO subscriptions(
	feed_key, status, subscribed_at, last_refreshed_at, last_refresh_error,
	auto_download_enabled, auto_download_limit
) VALUES (?, ?, ?, ?, NULL, ?, ?)
ON CONFLICT(feed_key) DO UPDATE SET
	status = excluded.status,
	subscribed_at = CASE
		WHEN subscriptions.status = 'cancelled' THEN excluded.subscribed_at
		ELSE subscriptions.subscribed_at
	END,
	last_refreshed_at = excluded.last_refreshed_at,
	last_refresh_error = NULL
`, key.Raw, string(core.SubscriptionActive), now.Format(time.RFC3339Nano), now.Format(time.RFC3339Nano), autoInt, int(autoLimit))
	if err != nil {
		return core.SubscriptionSnapshot{}, err
	}
	episodes, err := retainExistingLinkKeys(tx, key, parsed.Episodes)
	if err != nil {
		return core.SubscriptionSnapshot{}, err
	}
	if err := upsertEpisodesTx(tx, key, episodes, now); err != nil {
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
		return core.SubscriptionSnapshot{}, fmt.Errorf("subscription missing after confirm")
	}
	return *snap, nil
}

func (r *subscriptionRepository) ApplyRefresh(feedKey core.FeedKey, parsed core.ParsedFeed, finalCanonicalURL *string) (core.RefreshApplyResult, error) {
	now := time.Now().UTC()
	tx, err := r.db.Begin()
	if err != nil {
		return core.RefreshApplyResult{}, err
	}
	defer func() { _ = tx.Rollback() }()

	var canonical string
	err = tx.QueryRow(`SELECT canonical_url FROM feeds WHERE feed_key = ?`, feedKey.Raw).Scan(&canonical)
	if err == sql.ErrNoRows {
		return core.RefreshApplyResult{}, fmt.Errorf("feed not found")
	}
	if err != nil {
		return core.RefreshApplyResult{}, err
	}
	if finalCanonicalURL != nil && *finalCanonicalURL != "" {
		// Keep FeedKey stable; optionally record final URL string as canonical display if same host path — L2 keeps original canonical.
		_ = finalCanonicalURL
	}

	if err := upsertFeedTx(tx, feedKey, canonical, parsed, now); err != nil {
		return core.RefreshApplyResult{}, err
	}
	_, err = tx.Exec(`
UPDATE subscriptions
SET last_refreshed_at = ?, last_refresh_error = NULL
WHERE feed_key = ?
`, now.Format(time.RFC3339Nano), feedKey.Raw)
	if err != nil {
		return core.RefreshApplyResult{}, err
	}

	episodes, err := retainExistingLinkKeys(tx, feedKey, parsed.Episodes)
	if err != nil {
		return core.RefreshApplyResult{}, err
	}
	existing := map[string]struct{}{}
	rows, err := tx.Query(`SELECT episode_key FROM episodes WHERE feed_key = ?`, feedKey.Raw)
	if err != nil {
		return core.RefreshApplyResult{}, err
	}
	for rows.Next() {
		var ek string
		if err := rows.Scan(&ek); err != nil {
			rows.Close()
			return core.RefreshApplyResult{}, err
		}
		existing[ek] = struct{}{}
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return core.RefreshApplyResult{}, err
	}

	var newly []core.EpisodeSnapshot
	for _, ep := range episodes {
		if _, ok := existing[ep.EpisodeKey.Raw]; !ok {
			newly = append(newly, core.EpisodeSnapshot{
				FeedKey:      feedKey,
				EpisodeKey:   ep.EpisodeKey,
				Title:        ep.Title,
				GUID:         ep.GUID,
				Link:         ep.Link,
				PubDate:      ep.PubDate,
				DurationMs:   ep.DurationMs,
				EnclosureURL: ep.EnclosureURL,
				Summary:      ep.Summary,
			})
		}
	}
	if err := upsertEpisodesTx(tx, feedKey, episodes, now); err != nil {
		return core.RefreshApplyResult{}, err
	}
	if err := tx.Commit(); err != nil {
		return core.RefreshApplyResult{}, err
	}
	snap, err := r.FetchSubscription(feedKey)
	if err != nil {
		return core.RefreshApplyResult{}, err
	}
	if snap == nil {
		return core.RefreshApplyResult{}, fmt.Errorf("subscription missing after refresh")
	}
	return core.RefreshApplyResult{Subscription: *snap, NewlyInsertedEpisodes: newly}, nil
}

func (r *subscriptionRepository) MarkRefreshFailure(feedKey core.FeedKey, message string) error {
	_, err := r.db.Exec(`
UPDATE subscriptions SET last_refresh_error = ? WHERE feed_key = ?
`, message, feedKey.Raw)
	return err
}

func (r *subscriptionRepository) CancelSubscription(feedKey core.FeedKey) (core.SubscriptionSnapshot, error) {
	return r.setStatus(feedKey, core.SubscriptionCancelled)
}

func (r *subscriptionRepository) Resubscribe(feedKey core.FeedKey) (core.SubscriptionSnapshot, error) {
	return r.setStatus(feedKey, core.SubscriptionActive)
}

func (r *subscriptionRepository) DeletePodcast(feedKey core.FeedKey) (core.DeletePodcastResult, error) {
	deletion, err := r.deletePodcast(feedKey, "")
	return deletion.Result, err
}

type PodcastDeletion struct {
	Result     core.DeletePodcastResult
	AssetPaths []string
	Jobs       []core.EpisodeKey
}

func (s *Store) DeletePodcastForSync(feedKey core.FeedKey, userID string) (PodcastDeletion, error) {
	return (&subscriptionRepository{db: s.db}).deletePodcast(feedKey, userID)
}

func (r *subscriptionRepository) deletePodcast(feedKey core.FeedKey, userID string) (PodcastDeletion, error) {
	tx, err := r.db.Begin()
	if err != nil {
		return PodcastDeletion{}, err
	}
	defer func() { _ = tx.Rollback() }()

	deletion := PodcastDeletion{Result: core.DeletePodcastResult{FeedKey: feedKey}}
	if err := tx.QueryRow(`SELECT COUNT(*) FROM episodes WHERE feed_key = ?`, feedKey.Raw).Scan(&deletion.Result.RemovedEpisodes); err != nil {
		return PodcastDeletion{}, err
	}
	paths, err := collectDeletionPaths(tx, `SELECT relative_path FROM download_assets WHERE feed_key = ?`, feedKey)
	if err != nil {
		return PodcastDeletion{}, err
	}
	deletion.Result.RemovedDownloads = len(paths)
	for _, path := range paths {
		if path.Valid {
			deletion.AssetPaths = append(deletion.AssetPaths, path.String)
		}
	}
	jobs, err := collectDeletionPaths(tx, `SELECT episode_key FROM download_jobs WHERE feed_key = ?`, feedKey)
	if err != nil {
		return PodcastDeletion{}, err
	}
	for _, job := range jobs {
		deletion.Jobs = append(deletion.Jobs, core.EpisodeKey{Raw: job.String})
	}

	if userID != "" {
		if err := recordPodcastDeletion(tx, feedKey, userID); err != nil {
			return PodcastDeletion{}, err
		}
	}
	for _, table := range []string{"episode_states", "queue_entries", "favorites", "download_jobs", "download_assets", "episodes", "subscriptions", "feeds"} {
		if _, err := tx.Exec(`DELETE FROM `+table+` WHERE feed_key = ?`, feedKey.Raw); err != nil {
			return PodcastDeletion{}, err
		}
	}
	if _, err := tx.Exec(`
DELETE FROM listening_history
WHERE feed_key = ? AND (? = '' OR composite_key NOT IN (SELECT composite_key FROM cloud_episode_map WHERE feed_key = ?))`,
		feedKey.Raw, userID, feedKey.Raw); err != nil {
		return PodcastDeletion{}, err
	}
	if err := tx.Commit(); err != nil {
		return PodcastDeletion{}, err
	}
	return deletion, nil
}

func collectDeletionPaths(tx *sql.Tx, query string, feedKey core.FeedKey) ([]sql.NullString, error) {
	rows, err := tx.Query(query, feedKey.Raw)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var paths []sql.NullString
	for rows.Next() {
		var path sql.NullString
		if err := rows.Scan(&path); err != nil {
			return nil, err
		}
		paths = append(paths, path)
	}
	return paths, rows.Err()
}

func recordPodcastDeletion(tx *sql.Tx, feedKey core.FeedKey, userID string) error {
	stamp := time.Now().UTC().Format(time.RFC3339Nano)
	_, err := tx.Exec(`
INSERT OR IGNORE INTO sync_tombstones(kind, cloud_id, user_id, created_at)
SELECT 'subscription', cloud_podcast_id, ?1, ?2 FROM cloud_podcast_map WHERE feed_key = ?3
UNION ALL
SELECT 'queue', m.cloud_episode_id, ?1, ?2 FROM queue_entries q
JOIN cloud_episode_map m ON m.composite_key = q.composite_key WHERE q.feed_key = ?3
UNION ALL
SELECT 'favorite', m.cloud_episode_id, ?1, ?2 FROM favorites f
JOIN cloud_episode_map m ON m.composite_key = f.composite_key WHERE f.feed_key = ?3`, userID, stamp, feedKey.Raw)
	if err != nil {
		return err
	}
	_, err = tx.Exec(`
INSERT INTO listening_history(composite_key, feed_key, episode_key, identity_source, title, last_listened_at, is_deleted)
SELECT s.composite_key, s.feed_key, s.episode_key, s.identity_source, s.title, ?2, 1
FROM episode_states s JOIN cloud_episode_map m ON m.composite_key = s.composite_key WHERE s.feed_key = ?1
ON CONFLICT(composite_key) DO NOTHING`, feedKey.Raw, stamp)
	if err != nil {
		return err
	}
	_, err = tx.Exec(`
UPDATE listening_history
SET is_deleted = 1, last_listened_at = CASE WHEN julianday(last_listened_at) > julianday(?2) THEN last_listened_at ELSE ?2 END
WHERE feed_key = ?1 AND composite_key IN (SELECT composite_key FROM cloud_episode_map WHERE feed_key = ?1)`, feedKey.Raw, stamp)
	return err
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

func (r *subscriptionRepository) UpdateAutoDownload(feedKey core.FeedKey, enabled bool, limit core.AutoDownloadLimit) (core.SubscriptionSnapshot, error) {
	switch limit {
	case core.AutoDownloadOne, core.AutoDownloadThree, core.AutoDownloadFive:
	default:
		limit = core.AutoDownloadOne
	}
	enabledInt := 0
	if enabled {
		enabledInt = 1
	}
	res, err := r.db.Exec(`
UPDATE subscriptions
SET auto_download_enabled = ?, auto_download_limit = ?
WHERE feed_key = ?
`, enabledInt, int(limit), feedKey.Raw)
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

func (r *subscriptionRepository) ListEpisodes(feedKey core.FeedKey, limit, offset int) ([]core.EpisodeSnapshot, error) {
	if limit <= 0 {
		limit = 50
	}
	rows, err := r.db.Query(`
SELECT episode_key, identity_source, title, guid, link, pub_date, duration_ms, enclosure_url, summary, content_updated_at
FROM episodes
WHERE feed_key = ?
ORDER BY pub_date DESC, title ASC, episode_key ASC
LIMIT ? OFFSET ?
`, feedKey.Raw, limit, offset)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var out []core.EpisodeSnapshot
	for rows.Next() {
		var (
			ek, source, title                          string
			guid, link, pubDate, enc, summary, updated sql.NullString
			duration                                   sql.NullInt64
		)
		if err := rows.Scan(&ek, &source, &title, &guid, &link, &pubDate, &duration, &enc, &summary, &updated); err != nil {
			return nil, err
		}
		var dur *int
		if duration.Valid {
			v := int(duration.Int64)
			dur = &v
		}
		out = append(out, core.EpisodeSnapshot{
			FeedKey:          feedKey,
			EpisodeKey:       core.EpisodeKey{Raw: ek, Source: core.EpisodeIdentitySource(source)},
			Title:            title,
			GUID:             nullStringPtr(guid),
			Link:             nullStringPtr(link),
			PubDate:          nullTimePtr(pubDate),
			DurationMs:       dur,
			EnclosureURL:     nullStringPtr(enc),
			Summary:          nullStringPtr(summary),
			ContentUpdatedAt: nullTimePtr(updated),
		})
	}
	return out, rows.Err()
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

func upsertFeedTx(tx *sql.Tx, key core.FeedKey, canonicalURL string, parsed core.ParsedFeed, now time.Time) error {
	_, err := tx.Exec(`
INSERT INTO feeds(feed_key, canonical_url, title, author, summary, artwork_url, updated_at)
VALUES (?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(feed_key) DO UPDATE SET
	canonical_url = excluded.canonical_url,
	title = excluded.title,
	author = excluded.author,
	summary = excluded.summary,
	artwork_url = excluded.artwork_url,
	updated_at = excluded.updated_at
WHERE feeds.canonical_url IS NOT excluded.canonical_url OR feeds.title IS NOT excluded.title
	OR feeds.author IS NOT excluded.author OR feeds.summary IS NOT excluded.summary
	OR feeds.artwork_url IS NOT excluded.artwork_url
`, key.Raw, canonicalURL, parsed.Title, nullString(parsed.Author), nullString(strPtr(parsed.Summary)), nullString(parsed.ArtworkURL), now.Format(time.RFC3339Nano))
	return err
}

func retainExistingLinkKeys(tx *sql.Tx, feedKey core.FeedKey, episodes []core.ParsedEpisode) ([]core.ParsedEpisode, error) {
	if !slices.ContainsFunc(episodes, func(ep core.ParsedEpisode) bool { return ep.EpisodeKey.Source == core.IdentityLink }) {
		return episodes, nil
	}
	rows, err := tx.Query(`
		SELECT episode_key, link FROM episodes WHERE feed_key = ? AND identity_source = 'link'
	`, feedKey.Raw)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	keys := make(map[string][]string)
	for rows.Next() {
		var old string
		var link sql.NullString
		if err := rows.Scan(&old, &link); err != nil {
			return nil, err
		}
		if canonical := core.ResolveEpisodeKey(nil, nullStringPtr(link), nil, nil, nil); canonical != nil {
			keys[canonical.Raw] = append(keys[canonical.Raw], old)
		}
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	resolved := slices.Clone(episodes)
	for i, ep := range resolved {
		if aliases := keys[ep.EpisodeKey.Raw]; ep.EpisodeKey.Source == core.IdentityLink && len(aliases) == 1 {
			resolved[i].EpisodeKey.Raw = aliases[0]
		}
	}
	return resolved, nil
}

func upsertEpisodesTx(tx *sql.Tx, feedKey core.FeedKey, episodes []core.ParsedEpisode, now time.Time) error {
	for _, ep := range episodes {
		composite := feedKey.Raw + "|" + ep.EpisodeKey.Raw
		var pub any
		if ep.PubDate != nil {
			pub = ep.PubDate.UTC().Format(time.RFC3339Nano)
		}
		var dur any
		if ep.DurationMs != nil {
			dur = *ep.DurationMs
		}
		_, err := tx.Exec(`
INSERT INTO episodes(
	composite_key, feed_key, episode_key, identity_source, title,
	guid, link, enclosure_url, pub_date, duration_ms, summary, author, content_updated_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(composite_key) DO UPDATE SET
	identity_source = excluded.identity_source,
	title = excluded.title,
	guid = excluded.guid,
	link = excluded.link,
	enclosure_url = excluded.enclosure_url,
	pub_date = excluded.pub_date,
	duration_ms = excluded.duration_ms,
	summary = excluded.summary,
	author = excluded.author,
	content_updated_at = excluded.content_updated_at
WHERE episodes.identity_source IS NOT excluded.identity_source OR episodes.title IS NOT excluded.title
	OR episodes.guid IS NOT excluded.guid OR episodes.link IS NOT excluded.link
	OR episodes.enclosure_url IS NOT excluded.enclosure_url OR episodes.pub_date IS NOT excluded.pub_date
	OR episodes.duration_ms IS NOT excluded.duration_ms OR episodes.summary IS NOT excluded.summary
	OR episodes.author IS NOT excluded.author
`, composite, feedKey.Raw, ep.EpisodeKey.Raw, string(ep.EpisodeKey.Source), ep.Title,
			nullString(ep.GUID), nullString(ep.Link), nullString(ep.EnclosureURL), pub, dur,
			nullString(ep.Summary), nullString(ep.Author), now.Format(time.RFC3339Nano))
		if err != nil {
			return err
		}
	}
	return nil
}

func strPtr(s string) *string {
	if s == "" {
		return nil
	}
	return &s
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
		subAt, err := parseTime(subscribedAt)
		if err != nil {
			return nil, err
		}
		updAt, err := parseTime(updatedAt)
		if err != nil {
			return nil, err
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
		out = append(out, core.SubscriptionSnapshot{
			FeedKey:             core.FeedKey{Raw: feedKey},
			Status:              core.SubscriptionStatus(status),
			SubscribedAt:        subAt,
			LastRefreshedAt:     nullTimePtr(lastRefreshed),
			LastRefreshError:    nullStringPtr(lastErr),
			AutoDownloadEnabled: autoEnabled != 0,
			AutoDownloadLimit:   core.AutoDownloadLimit(autoLimit),
			Feed:                feed,
		})
	}
	return out, rows.Err()
}

func parseTime(raw string) (time.Time, error) {
	if t, err := time.Parse(time.RFC3339Nano, raw); err == nil {
		return t, nil
	}
	return time.Parse(time.RFC3339, raw)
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
	t, err := parseTime(v.String)
	if err != nil {
		return nil
	}
	return &t
}

var _ core.SubscriptionRepository = (*subscriptionRepository)(nil)
