package persistence

import (
	"database/sql"
	"strings"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

type syncStore struct {
	db *sql.DB
}

// Sync returns the sync mapping / tombstone / meta store.
func (s *Store) Sync() core.SyncStore {
	return &syncStore{db: s.db}
}

func (r *syncStore) UpsertPodcastMap(m core.CloudPodcastMap) error {
	now := m.UpdatedAt
	if now.IsZero() {
		now = time.Now().UTC()
	}
	_, err := r.db.Exec(`
INSERT INTO cloud_podcast_map(feed_key, cloud_podcast_id, feed_url, updated_at, itunes_id)
VALUES (?, ?, ?, ?, ?)
ON CONFLICT(feed_key) DO UPDATE SET
	cloud_podcast_id = excluded.cloud_podcast_id,
	feed_url = excluded.feed_url,
	itunes_id = excluded.itunes_id,
	updated_at = excluded.updated_at
`, m.FeedKey.Raw, m.CloudPodcastID, m.FeedURL, now.Format(time.RFC3339Nano), m.ItunesID)
	return err
}

func (r *syncStore) FetchPodcastMapByFeed(feedKey core.FeedKey) (*core.CloudPodcastMap, error) {
	row := r.db.QueryRow(`
SELECT feed_key, cloud_podcast_id, feed_url, updated_at, itunes_id FROM cloud_podcast_map WHERE feed_key = ?
`, feedKey.Raw)
	return scanPodcastMap(row)
}

func (r *syncStore) FetchPodcastMapByCloudID(cloudID string) (*core.CloudPodcastMap, error) {
	row := r.db.QueryRow(`
SELECT feed_key, cloud_podcast_id, feed_url, updated_at, itunes_id FROM cloud_podcast_map WHERE cloud_podcast_id = ?
`, cloudID)
	return scanPodcastMap(row)
}

func (r *syncStore) UpsertEpisodeMap(m core.CloudEpisodeMap) error {
	now := m.UpdatedAt
	if now.IsZero() {
		now = time.Now().UTC()
	}
	_, err := r.db.Exec(`
INSERT INTO cloud_episode_map(composite_key, feed_key, episode_key, cloud_episode_id, cloud_podcast_id, updated_at)
VALUES (?, ?, ?, ?, ?, ?)
ON CONFLICT(composite_key) DO UPDATE SET
	cloud_episode_id = excluded.cloud_episode_id,
	cloud_podcast_id = excluded.cloud_podcast_id,
	updated_at = excluded.updated_at
`, m.CompositeKey(), m.FeedKey.Raw, m.EpisodeKey.Raw, m.CloudEpisodeID, m.CloudPodcastID, now.Format(time.RFC3339Nano))
	return err
}

func (r *syncStore) FetchEpisodeMapByComposite(composite string) (*core.CloudEpisodeMap, error) {
	row := r.db.QueryRow(`
SELECT feed_key, episode_key, cloud_episode_id, cloud_podcast_id, updated_at
FROM cloud_episode_map WHERE composite_key = ?
`, composite)
	return scanEpisodeMap(row)
}

func (r *syncStore) FetchEpisodeMapByCloudID(cloudID string) (*core.CloudEpisodeMap, error) {
	row := r.db.QueryRow(`
SELECT feed_key, episode_key, cloud_episode_id, cloud_podcast_id, updated_at
FROM cloud_episode_map WHERE cloud_episode_id = ?
`, cloudID)
	return scanEpisodeMap(row)
}

func (r *syncStore) RecordTombstone(kind, cloudID, userID string) error {
	_, err := r.db.Exec(`
INSERT INTO sync_tombstones(kind, cloud_id, user_id, created_at)
VALUES (?, ?, ?, ?)
ON CONFLICT(kind, cloud_id, user_id) DO NOTHING
`, kind, cloudID, userID, time.Now().UTC().Format(time.RFC3339Nano))
	return err
}

func (r *syncStore) PendingTombstones(kind, userID string) ([]string, error) {
	rows, err := r.db.Query(`
SELECT cloud_id FROM sync_tombstones WHERE kind = ? AND user_id = ?
`, kind, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}

func (r *syncStore) ResolveTombstones(kind, userID string, cloudIDs []string) error {
	for _, id := range cloudIDs {
		if _, err := r.db.Exec(`
DELETE FROM sync_tombstones WHERE kind = ? AND user_id = ? AND cloud_id = ?
`, kind, userID, id); err != nil {
			return err
		}
	}
	return nil
}

func (r *syncStore) ClearTombstonesForUser(userID string) error {
	_, err := r.db.Exec(`DELETE FROM sync_tombstones WHERE user_id = ?`, userID)
	return err
}

func (r *syncStore) GetMeta(userID, key string) (string, bool, error) {
	var value string
	err := r.db.QueryRow(`SELECT value FROM sync_meta WHERE user_id = ? AND key = ?`, userID, key).Scan(&value)
	if err == sql.ErrNoRows {
		return "", false, nil
	}
	if err != nil {
		return "", false, err
	}
	return value, true, nil
}

func (r *syncStore) SetMeta(userID, key, value string) error {
	_, err := r.db.Exec(`
INSERT INTO sync_meta(user_id, key, value) VALUES (?, ?, ?)
ON CONFLICT(user_id, key) DO UPDATE SET value = excluded.value
`, userID, key, value)
	return err
}

func (r *syncStore) ClearMetaForUser(userID string) error {
	_, err := r.db.Exec(`DELETE FROM sync_meta WHERE user_id = ?`, userID)
	return err
}

func scanPodcastMap(row scannable) (*core.CloudPodcastMap, error) {
	var feedKey, cloudID, updated, itunesID string
	var feedURL sql.NullString
	if err := row.Scan(&feedKey, &cloudID, &feedURL, &updated, &itunesID); err != nil {
		if err == sql.ErrNoRows {
			return nil, nil
		}
		return nil, err
	}
	upd, err := parseTime(updated)
	if err != nil {
		return nil, err
	}
	return &core.CloudPodcastMap{
		FeedKey:        core.FeedKey{Raw: feedKey},
		CloudPodcastID: cloudID,
		ItunesID:       itunesID,
		FeedURL:        nullStringValue(feedURL),
		UpdatedAt:      upd,
	}, nil
}

func scanEpisodeMap(row scannable) (*core.CloudEpisodeMap, error) {
	var feedKey, ek, cloudEp, cloudPod, updated string
	if err := row.Scan(&feedKey, &ek, &cloudEp, &cloudPod, &updated); err != nil {
		if err == sql.ErrNoRows {
			return nil, nil
		}
		return nil, err
	}
	upd, err := parseTime(updated)
	if err != nil {
		return nil, err
	}
	return &core.CloudEpisodeMap{
		FeedKey:        core.FeedKey{Raw: feedKey},
		EpisodeKey:     core.EpisodeKey{Raw: ek},
		CloudEpisodeID: cloudEp,
		CloudPodcastID: cloudPod,
		UpdatedAt:      upd,
	}, nil
}

func nullStringValue(v sql.NullString) string {
	if !v.Valid {
		return ""
	}
	return v.String
}

// JoinCSV joins ids for meta storage.
func JoinCSV(ids []string) string {
	return strings.Join(ids, ",")
}

// SplitCSV splits meta CSV.
func SplitCSV(raw string) []string {
	if raw == "" {
		return nil
	}
	parts := strings.Split(raw, ",")
	var out []string
	for _, p := range parts {
		p = strings.TrimSpace(p)
		if p != "" {
			out = append(out, p)
		}
	}
	return out
}

var _ core.SyncStore = (*syncStore)(nil)
