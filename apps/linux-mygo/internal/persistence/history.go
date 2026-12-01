package persistence

import (
	"database/sql"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

type historyRepository struct {
	db *sql.DB
}

func (r *historyRepository) ListHistory(limit int) ([]core.ListeningHistorySnapshot, error) {
	if limit <= 0 {
		limit = 100
	}
	return r.listHistory(false, limit)
}

func (r *historyRepository) listHistory(includeDeleted bool, limit int) ([]core.ListeningHistorySnapshot, error) {
	rows, err := r.db.Query(`
SELECT h.feed_key, h.episode_key, COALESCE(e.identity_source, h.identity_source),
	COALESCE(NULLIF(e.title, ''), h.title), COALESCE(NULLIF(e.enclosure_url, ''), h.enclosure_url),
	COALESCE(e.duration_ms, h.duration_ms), h.last_listened_at, h.is_deleted
FROM listening_history h
LEFT JOIN episodes e ON e.composite_key = h.composite_key
WHERE (? OR h.is_deleted = 0)
ORDER BY h.last_listened_at DESC
LIMIT ?`, includeDeleted, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []core.ListeningHistorySnapshot
	for rows.Next() {
		item, err := scanHistory(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, item)
	}
	return out, rows.Err()
}

func (r *historyRepository) UpsertHistory(item core.ListeningHistorySnapshot) error {
	at := item.LastListenedAt
	if at.IsZero() {
		at = time.Now().UTC()
	}
	_, err := r.db.Exec(`
INSERT INTO listening_history(
	composite_key, feed_key, episode_key, identity_source,
	title, enclosure_url, duration_ms, last_listened_at, is_deleted
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(composite_key) DO UPDATE SET
	title = excluded.title,
	enclosure_url = excluded.enclosure_url,
	duration_ms = excluded.duration_ms,
	last_listened_at = excluded.last_listened_at,
	identity_source = excluded.identity_source,
	is_deleted = excluded.is_deleted
WHERE julianday(excluded.last_listened_at) > julianday(listening_history.last_listened_at)
	OR (julianday(excluded.last_listened_at) = julianday(listening_history.last_listened_at)
		AND excluded.is_deleted >= listening_history.is_deleted)
`, item.CompositeKey(), item.FeedKey.Raw, item.EpisodeKey.Raw, string(item.EpisodeKey.Source),
		item.Title, nullString(item.EnclosureURL), nullInt(item.DurationMs), at.UTC().Format(time.RFC3339Nano), item.IsDeleted)
	return err
}

func (r *historyRepository) ClearHistory() error {
	stamp := time.Now().UTC().Format(time.RFC3339Nano)
	_, err := r.db.Exec(`
UPDATE listening_history
SET is_deleted = 1, last_listened_at = CASE
	WHEN julianday(last_listened_at) > julianday(?) THEN last_listened_at
	ELSE ?
END
WHERE is_deleted = 0`, stamp, stamp)
	return err
}

func (r *historyRepository) RemoveAllForFeed(feedKey core.FeedKey) error {
	_, err := r.db.Exec(`DELETE FROM listening_history WHERE feed_key = ?`, feedKey.Raw)
	return err
}

func scanHistory(scanner interface {
	Scan(dest ...any) error
}) (core.ListeningHistorySnapshot, error) {
	var (
		feedKey, episodeKey, source, title, listened string
		enclosure                                    sql.NullString
		duration                                     sql.NullInt64
		deleted                                      bool
	)
	if err := scanner.Scan(&feedKey, &episodeKey, &source, &title, &enclosure, &duration, &listened, &deleted); err != nil {
		return core.ListeningHistorySnapshot{}, err
	}
	at, err := parseTime(listened)
	if err != nil {
		return core.ListeningHistorySnapshot{}, err
	}
	return core.ListeningHistorySnapshot{
		FeedKey:        core.FeedKey{Raw: feedKey},
		EpisodeKey:     core.EpisodeKey{Raw: episodeKey, Source: core.EpisodeIdentitySource(source)},
		Title:          title,
		EnclosureURL:   nullStringPtr(enclosure),
		DurationMs:     nullIntPtr(duration),
		LastListenedAt: at,
		IsDeleted:      deleted,
	}, nil
}

var _ core.ListeningHistoryRepository = (*historyRepository)(nil)
