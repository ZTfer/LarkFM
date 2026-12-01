package persistence

import (
	"database/sql"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

type favoriteRepository struct {
	db *sql.DB
}

func (r *favoriteRepository) ListFavorites() ([]core.FavoriteSnapshot, error) {
	rows, err := r.db.Query(`
SELECT f.feed_key, f.episode_key, COALESCE(e.identity_source, f.identity_source),
	COALESCE(NULLIF(e.title, ''), f.title), COALESCE(NULLIF(e.enclosure_url, ''), f.enclosure_url),
	COALESCE(e.duration_ms, f.duration_ms), f.favorited_at
FROM favorites f
LEFT JOIN episodes e ON e.composite_key = f.composite_key
ORDER BY f.favorited_at DESC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []core.FavoriteSnapshot
	for rows.Next() {
		item, err := scanFavorite(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, item)
	}
	return out, rows.Err()
}

func (r *favoriteRepository) IsFavorite(feedKey core.FeedKey, episodeKey core.EpisodeKey) (bool, error) {
	var n int
	err := r.db.QueryRow(
		`SELECT COUNT(*) FROM favorites WHERE feed_key = ? AND episode_key = ?`,
		feedKey.Raw, episodeKey.Raw,
	).Scan(&n)
	return n > 0, err
}

func (r *favoriteRepository) AddFavorite(item core.FavoriteSnapshot) error {
	at := item.FavoritedAt
	if at.IsZero() {
		at = time.Now().UTC()
	}
	_, err := r.db.Exec(`
INSERT INTO favorites(
	composite_key, feed_key, episode_key, identity_source,
	title, enclosure_url, duration_ms, favorited_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(composite_key) DO UPDATE SET
	title = excluded.title,
	enclosure_url = excluded.enclosure_url,
	duration_ms = excluded.duration_ms,
	favorited_at = excluded.favorited_at,
	identity_source = excluded.identity_source
`, item.CompositeKey(), item.FeedKey.Raw, item.EpisodeKey.Raw, string(item.EpisodeKey.Source),
		item.Title, nullString(item.EnclosureURL), nullInt(item.DurationMs), at.UTC().Format(time.RFC3339Nano))
	return err
}

func (r *favoriteRepository) RemoveFavorite(feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
	_, err := r.db.Exec(`DELETE FROM favorites WHERE feed_key = ? AND episode_key = ?`, feedKey.Raw, episodeKey.Raw)
	return err
}

func (r *favoriteRepository) RemoveAllForFeed(feedKey core.FeedKey) error {
	_, err := r.db.Exec(`DELETE FROM favorites WHERE feed_key = ?`, feedKey.Raw)
	return err
}

func scanFavorite(scanner interface {
	Scan(dest ...any) error
}) (core.FavoriteSnapshot, error) {
	var (
		feedKey, episodeKey, source, title, favorited string
		enclosure                                     sql.NullString
		duration                                      sql.NullInt64
	)
	if err := scanner.Scan(&feedKey, &episodeKey, &source, &title, &enclosure, &duration, &favorited); err != nil {
		return core.FavoriteSnapshot{}, err
	}
	at, err := parseTime(favorited)
	if err != nil {
		return core.FavoriteSnapshot{}, err
	}
	return core.FavoriteSnapshot{
		FeedKey:      core.FeedKey{Raw: feedKey},
		EpisodeKey:   core.EpisodeKey{Raw: episodeKey, Source: core.EpisodeIdentitySource(source)},
		Title:        title,
		EnclosureURL: nullStringPtr(enclosure),
		DurationMs:   nullIntPtr(duration),
		FavoritedAt:  at,
	}, nil
}

var _ core.FavoriteRepository = (*favoriteRepository)(nil)
