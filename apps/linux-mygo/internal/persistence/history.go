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
	rows, err := r.db.Query(`
SELECT feed_key, episode_key, identity_source, title, enclosure_url, duration_ms, last_listened_at
FROM listening_history
ORDER BY last_listened_at DESC
LIMIT ?`, limit)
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
	title, enclosure_url, duration_ms, last_listened_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(composite_key) DO UPDATE SET
	title = excluded.title,
	enclosure_url = excluded.enclosure_url,
	duration_ms = excluded.duration_ms,
	last_listened_at = excluded.last_listened_at,
	identity_source = excluded.identity_source
`, item.CompositeKey(), item.FeedKey.Raw, item.EpisodeKey.Raw, string(item.EpisodeKey.Source),
		item.Title, nullString(item.EnclosureURL), nullInt(item.DurationMs), at.UTC().Format(time.RFC3339Nano))
	return err
}

func (r *historyRepository) ClearHistory() error {
	_, err := r.db.Exec(`DELETE FROM listening_history`)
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
	)
	if err := scanner.Scan(&feedKey, &episodeKey, &source, &title, &enclosure, &duration, &listened); err != nil {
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
	}, nil
}

var _ core.ListeningHistoryRepository = (*historyRepository)(nil)
