package persistence

import (
	"database/sql"
	"fmt"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// SyncLibrary adapts Store repositories to core.SyncLibrary.
type SyncLibrary struct {
	store *Store
}

// NewSyncLibrary builds a sync library bridge.
func NewSyncLibrary(store *Store) *SyncLibrary {
	return &SyncLibrary{store: store}
}

func (l *SyncLibrary) LastUserID() (string, error) {
	id, _, err := l.store.Settings().Get(core.SettingLastUserID)
	return id, err
}

func (l *SyncLibrary) ListSyncHistory() ([]core.ListeningHistorySnapshot, error) {
	return (&historyRepository{db: l.store.db}).listHistory(true, -1)
}

func (l *SyncLibrary) ListSubscriptions(includingCancelled bool) ([]core.SubscriptionSnapshot, error) {
	return l.store.Subscriptions().ListSubscriptions(includingCancelled)
}

func (l *SyncLibrary) EnsureFeed(canonicalURL, title string, author, summary, artwork *string, updatedAt ...time.Time) (core.FeedKey, error) {
	key, canonical, err := core.FeedKeyFromRawURL(canonicalURL)
	if err != nil {
		return core.FeedKey{}, err
	}
	stamp := time.Now().UTC()
	if len(updatedAt) > 0 {
		stamp = updatedAt[0]
	}
	_, err = l.store.db.Exec(`
INSERT INTO feeds(feed_key, canonical_url, title, author, summary, artwork_url, updated_at)
VALUES (?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(feed_key) DO UPDATE SET
	title = excluded.title,
	author = COALESCE(excluded.author, feeds.author),
	summary = COALESCE(excluded.summary, feeds.summary),
	artwork_url = COALESCE(excluded.artwork_url, feeds.artwork_url),
	updated_at = excluded.updated_at
WHERE julianday(excluded.updated_at) > julianday(feeds.updated_at)
`, key.Raw, canonical, title, nullString(author), nullString(summary), nullString(artwork), stamp.UTC().Format(time.RFC3339Nano))
	return key, err
}

func (l *SyncLibrary) EnsureActiveSubscription(feedKey core.FeedKey) error {
	now := time.Now().UTC().Format(time.RFC3339Nano)
	_, err := l.store.db.Exec(`
INSERT INTO subscriptions(feed_key, status, subscribed_at, last_refreshed_at, last_refresh_error, auto_download_enabled, auto_download_limit)
VALUES (?, 'active', ?, NULL, NULL, 0, 1)
ON CONFLICT(feed_key) DO UPDATE SET status = 'active', last_refresh_error = NULL
`, feedKey.Raw, now)
	return err
}

func (l *SyncLibrary) CancelSubscription(feedKey core.FeedKey) error {
	_, err := l.store.Subscriptions().CancelSubscription(feedKey)
	return err
}

func (l *SyncLibrary) UpsertEpisode(ep core.CatalogEpisode) error {
	_, err := l.store.db.Exec(`
INSERT INTO episodes(
	composite_key, feed_key, episode_key, identity_source, title, guid, link, enclosure_url,
	pub_date, duration_ms, summary, author, content_updated_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(composite_key) DO UPDATE SET
	title = excluded.title,
	guid = COALESCE(excluded.guid, episodes.guid),
	link = COALESCE(excluded.link, episodes.link),
	enclosure_url = COALESCE(excluded.enclosure_url, episodes.enclosure_url),
	pub_date = COALESCE(excluded.pub_date, episodes.pub_date),
	duration_ms = COALESCE(excluded.duration_ms, episodes.duration_ms),
	summary = COALESCE(excluded.summary, episodes.summary),
	author = COALESCE(excluded.author, episodes.author),
	content_updated_at = COALESCE(excluded.content_updated_at, episodes.content_updated_at)
WHERE episodes.content_updated_at IS NULL
	OR julianday(excluded.content_updated_at) > julianday(episodes.content_updated_at)
`, ep.CompositeKey(), ep.FeedKey.Raw, ep.EpisodeKey.Raw, string(ep.EpisodeKey.Source), ep.Title,
		nullString(ep.GUID), nullString(ep.Link), nullString(ep.EnclosureURL), formatOptTime(ep.PubDate),
		nullInt(ep.DurationMs), nullString(ep.Summary), nullString(ep.Author), formatOptTime(ep.ContentUpdatedAt))
	return err
}

func (l *SyncLibrary) ListEpisodes(feedKey core.FeedKey, limit, offset int) ([]core.EpisodeSnapshot, error) {
	return l.store.Subscriptions().ListEpisodes(feedKey, limit, offset)
}

func (l *SyncLibrary) ListEpisodeStates() ([]core.EpisodeStateSnapshot, error) {
	rows, err := l.store.db.Query(`
SELECT feed_key, episode_key, identity_source, position_ms, duration_ms, is_completed, last_played_at, title, enclosure_url
FROM episode_states ORDER BY last_played_at DESC
`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []core.EpisodeStateSnapshot
	for rows.Next() {
		var feedKey, epKey, source, lastPlayed, title string
		var pos int
		var dur sql.NullInt64
		var completed int
		var enc sql.NullString
		if err := rows.Scan(&feedKey, &epKey, &source, &pos, &dur, &completed, &lastPlayed, &title, &enc); err != nil {
			return nil, err
		}
		t, err := time.Parse(time.RFC3339Nano, lastPlayed)
		if err != nil {
			t, _ = time.Parse(time.RFC3339, lastPlayed)
		}
		snap := core.EpisodeStateSnapshot{
			FeedKey:      core.FeedKey{Raw: feedKey},
			EpisodeKey:   core.EpisodeKey{Raw: epKey, Source: core.EpisodeIdentitySource(source)},
			PositionMs:   pos,
			IsCompleted:  completed != 0,
			LastPlayedAt: t,
			Title:        title,
		}
		if dur.Valid {
			v := int(dur.Int64)
			snap.DurationMs = &v
		}
		if enc.Valid {
			s := enc.String
			snap.EnclosureURL = &s
		}
		out = append(out, snap)
	}
	return out, rows.Err()
}

func (l *SyncLibrary) FetchEpisodeState(feedKey core.FeedKey, episodeKey core.EpisodeKey) (*core.EpisodeStateSnapshot, error) {
	return l.store.EpisodeStates().FetchState(feedKey, episodeKey)
}

func (l *SyncLibrary) UpsertProgress(snap core.EpisodeStateSnapshot) error {
	return l.store.EpisodeStates().UpsertProgress(snap)
}

func (l *SyncLibrary) ListFavorites() ([]core.FavoriteSnapshot, error) {
	return l.store.Favorites().ListFavorites()
}

func (l *SyncLibrary) AddFavorite(item core.FavoriteSnapshot) error {
	return l.store.Favorites().AddFavorite(item)
}

func (l *SyncLibrary) RemoveFavorite(feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
	return l.store.Favorites().RemoveFavorite(feedKey, episodeKey)
}

func (l *SyncLibrary) ListQueue() ([]core.QueueEntrySnapshot, error) {
	return l.store.Queue().ListQueue()
}

func (l *SyncLibrary) ReplaceQueue(items []core.QueueEntrySnapshot) error {
	tx, err := l.store.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.Exec(`DELETE FROM queue_entries`); err != nil {
		return err
	}
	for i, item := range items {
		if err := insertQueue(tx, item, i); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func (l *SyncLibrary) UpsertHistory(item core.ListeningHistorySnapshot) error {
	return l.store.History().UpsertHistory(item)
}

func (l *SyncLibrary) ClearUserState() error {
	subs, err := l.store.Subscriptions().ListSubscriptions(true)
	if err != nil {
		return err
	}
	for _, sub := range subs {
		if _, err := l.store.Subscriptions().DeletePodcast(sub.FeedKey); err != nil {
			return fmt.Errorf("clear feed %s: %w", sub.FeedKey.Raw, err)
		}
	}
	stmts := []string{
		`DELETE FROM episode_states`,
		`DELETE FROM favorites`,
		`DELETE FROM queue_entries`,
		`DELETE FROM listening_history`,
		`DELETE FROM cloud_podcast_map`,
		`DELETE FROM cloud_episode_map`,
		`DELETE FROM sync_meta`,
	}
	for _, s := range stmts {
		if _, err := l.store.db.Exec(s); err != nil {
			return err
		}
	}
	return nil
}

func formatOptTime(t *time.Time) any {
	if t == nil {
		return nil
	}
	return t.UTC().Format(time.RFC3339Nano)
}

var _ core.SyncLibrary = (*SyncLibrary)(nil)
