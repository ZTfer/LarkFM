package persistence

import (
	"database/sql"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

type episodeStateRepository struct {
	db *sql.DB
}

func (r *episodeStateRepository) UpsertProgress(snapshot core.EpisodeStateSnapshot) error {
	pos := snapshot.PositionMs
	if pos < 0 {
		pos = 0
	}
	var dur any
	if snapshot.DurationMs != nil {
		dur = *snapshot.DurationMs
	}
	completed := 0
	if snapshot.IsCompleted {
		completed = 1
	}
	_, err := r.db.Exec(`
INSERT INTO episode_states(
	composite_key, feed_key, episode_key, identity_source,
	position_ms, duration_ms, is_completed, last_played_at, title, enclosure_url
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(composite_key) DO UPDATE SET
	identity_source = excluded.identity_source,
	position_ms = excluded.position_ms,
	duration_ms = excluded.duration_ms,
	is_completed = excluded.is_completed,
	last_played_at = excluded.last_played_at,
	title = excluded.title,
	enclosure_url = excluded.enclosure_url
WHERE excluded.last_played_at >= episode_states.last_played_at
`, snapshot.CompositeKey(), snapshot.FeedKey.Raw, snapshot.EpisodeKey.Raw, string(snapshot.EpisodeKey.Source),
		pos, dur, completed, snapshot.LastPlayedAt.UTC().Format(time.RFC3339Nano),
		snapshot.Title, nullString(snapshot.EnclosureURL))
	return err
}

func (r *episodeStateRepository) FetchState(feedKey core.FeedKey, episodeKey core.EpisodeKey) (*core.EpisodeStateSnapshot, error) {
	return r.scanOne(`composite_key = ?`, feedKey.Raw+"|"+episodeKey.Raw)
}

func (r *episodeStateRepository) FetchMostRecentlyPlayed() (*core.EpisodeStateSnapshot, error) {
	row := r.db.QueryRow(`
SELECT feed_key, episode_key, identity_source, position_ms, duration_ms, is_completed,
	last_played_at, title, enclosure_url
FROM episode_states
ORDER BY last_played_at DESC
LIMIT 1`)
	return scanEpisodeState(row)
}

func (r *episodeStateRepository) MarkCompleted(feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
	now := time.Now().UTC()
	existing, err := r.FetchState(feedKey, episodeKey)
	if err != nil {
		return err
	}
	if existing == nil {
		return r.UpsertProgress(core.EpisodeStateSnapshot{
			FeedKey:      feedKey,
			EpisodeKey:   episodeKey,
			PositionMs:   0,
			IsCompleted:  true,
			LastPlayedAt: now,
		})
	}
	existing.IsCompleted = true
	existing.LastPlayedAt = now
	return r.UpsertProgress(*existing)
}

func (r *episodeStateRepository) MarkUnplayed(feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
	now := time.Now().UTC()
	existing, err := r.FetchState(feedKey, episodeKey)
	if err != nil {
		return err
	}
	if existing == nil {
		return r.UpsertProgress(core.EpisodeStateSnapshot{
			FeedKey:      feedKey,
			EpisodeKey:   episodeKey,
			PositionMs:   0,
			IsCompleted:  false,
			LastPlayedAt: now,
		})
	}
	existing.IsCompleted = false
	existing.PositionMs = 0
	existing.LastPlayedAt = now
	return r.UpsertProgress(*existing)
}

func (r *episodeStateRepository) DeleteForFeed(feedKey core.FeedKey) error {
	_, err := r.db.Exec(`DELETE FROM episode_states WHERE feed_key = ?`, feedKey.Raw)
	return err
}

func (r *episodeStateRepository) scanOne(where string, args ...any) (*core.EpisodeStateSnapshot, error) {
	row := r.db.QueryRow(`
SELECT feed_key, episode_key, identity_source, position_ms, duration_ms, is_completed,
	last_played_at, title, enclosure_url
FROM episode_states
WHERE `+where, args...)
	return scanEpisodeState(row)
}

func scanEpisodeState(row *sql.Row) (*core.EpisodeStateSnapshot, error) {
	var (
		feedKey, episodeKey, source, lastPlayed, title string
		position                                       int
		duration                                       sql.NullInt64
		completed                                      int
		enclosure                                      sql.NullString
	)
	err := row.Scan(&feedKey, &episodeKey, &source, &position, &duration, &completed, &lastPlayed, &title, &enclosure)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	playedAt, err := parseTime(lastPlayed)
	if err != nil {
		return nil, err
	}
	var dur *int
	if duration.Valid {
		v := int(duration.Int64)
		dur = &v
	}
	return &core.EpisodeStateSnapshot{
		FeedKey:      core.FeedKey{Raw: feedKey},
		EpisodeKey:   core.EpisodeKey{Raw: episodeKey, Source: core.EpisodeIdentitySource(source)},
		PositionMs:   position,
		DurationMs:   dur,
		IsCompleted:  completed != 0,
		LastPlayedAt: playedAt,
		Title:        title,
		EnclosureURL: nullStringPtr(enclosure),
	}, nil
}

var _ core.EpisodeStateRepository = (*episodeStateRepository)(nil)
