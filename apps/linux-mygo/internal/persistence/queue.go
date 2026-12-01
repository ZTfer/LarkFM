package persistence

import (
	"database/sql"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

type queueRepository struct {
	db *sql.DB
}

func (r *queueRepository) ListQueue() ([]core.QueueEntrySnapshot, error) {
	rows, err := r.db.Query(`
SELECT q.feed_key, q.episode_key, COALESCE(e.identity_source, q.identity_source),
	COALESCE(NULLIF(e.title, ''), q.title), COALESCE(NULLIF(e.enclosure_url, ''), q.enclosure_url),
	COALESCE(e.duration_ms, q.duration_ms), q.sort_index, q.added_at
FROM queue_entries q
LEFT JOIN episodes e ON e.composite_key = q.composite_key
ORDER BY q.sort_index ASC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []core.QueueEntrySnapshot
	for rows.Next() {
		item, err := scanQueue(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, item)
	}
	return out, rows.Err()
}

func (r *queueRepository) PlayNext(entry core.QueueEntrySnapshot) (core.QueueInsertResult, error) {
	stampQueueEntry(&entry)
	exists, err := r.exists(entry.CompositeKey())
	if err != nil {
		return "", err
	}
	if exists {
		return core.QueueAlreadyQueued, nil
	}
	tx, err := r.db.Begin()
	if err != nil {
		return "", err
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.Exec(`UPDATE queue_entries SET sort_index = sort_index + 1`); err != nil {
		return "", err
	}
	if err := insertQueue(tx, entry, 0); err != nil {
		return "", err
	}
	if err := tx.Commit(); err != nil {
		return "", err
	}
	return core.QueueInserted, nil
}

func (r *queueRepository) AddToEnd(entry core.QueueEntrySnapshot) (core.QueueInsertResult, error) {
	stampQueueEntry(&entry)
	exists, err := r.exists(entry.CompositeKey())
	if err != nil {
		return "", err
	}
	if exists {
		return core.QueueAlreadyQueued, nil
	}
	var max sql.NullInt64
	if err := r.db.QueryRow(`SELECT MAX(sort_index) FROM queue_entries`).Scan(&max); err != nil {
		return "", err
	}
	idx := 0
	if max.Valid {
		idx = int(max.Int64) + 1
	}
	if err := insertQueue(r.db, entry, idx); err != nil {
		return "", err
	}
	return core.QueueInserted, nil
}

func (r *queueRepository) Remove(feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
	_, err := r.db.Exec(`DELETE FROM queue_entries WHERE feed_key = ? AND episode_key = ?`, feedKey.Raw, episodeKey.Raw)
	return err
}

// RemoveQueueEntryForSync removes the entry and records the matching cloud delete atomically.
func (s *Store) RemoveQueueEntryForSync(feedKey core.FeedKey, episodeKey core.EpisodeKey, userID string) error {
	if userID == "" {
		return s.Queue().Remove(feedKey, episodeKey)
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	composite := feedKey.Raw + "|" + episodeKey.Raw
	if _, err := tx.Exec(`
INSERT OR IGNORE INTO sync_tombstones(kind, cloud_id, user_id, created_at)
SELECT ?, m.cloud_episode_id, ?, ? FROM queue_entries q
JOIN cloud_episode_map m ON m.composite_key = q.composite_key WHERE q.composite_key = ?`,
		core.TombstoneQueue, userID, time.Now().UTC().Format(time.RFC3339Nano), composite); err != nil {
		return err
	}
	if _, err := tx.Exec(`DELETE FROM queue_entries WHERE composite_key = ?`, composite); err != nil {
		return err
	}
	return tx.Commit()
}

func (r *queueRepository) Move(from, to int) error {
	items, err := r.ListQueue()
	if err != nil {
		return err
	}
	if from < 0 || from >= len(items) || to < 0 || to > len(items) {
		return nil
	}
	item := items[from]
	items = append(items[:from], items[from+1:]...)
	if to > len(items) {
		to = len(items)
	}
	items = append(items[:to], append([]core.QueueEntrySnapshot{item}, items[to:]...)...)

	tx, err := r.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.Exec(`DELETE FROM queue_entries`); err != nil {
		return err
	}
	for i, e := range items {
		if err := insertQueue(tx, e, i); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func (r *queueRepository) PeekFront() (*core.QueueEntrySnapshot, error) {
	items, err := r.ListQueue()
	if err != nil || len(items) == 0 {
		return nil, err
	}
	front := items[0]
	return &front, nil
}

func (r *queueRepository) DequeueFront() (*core.QueueEntrySnapshot, error) {
	items, err := r.ListQueue()
	if err != nil || len(items) == 0 {
		return nil, err
	}
	front := items[0]
	if err := r.Remove(front.FeedKey, front.EpisodeKey); err != nil {
		return nil, err
	}
	return &front, nil
}

func (r *queueRepository) RemoveAllForFeed(feedKey core.FeedKey) error {
	_, err := r.db.Exec(`DELETE FROM queue_entries WHERE feed_key = ?`, feedKey.Raw)
	return err
}

func (r *queueRepository) exists(key string) (bool, error) {
	var n int
	err := r.db.QueryRow(`SELECT COUNT(*) FROM queue_entries WHERE composite_key = ?`, key).Scan(&n)
	return n > 0, err
}

type execer interface {
	Exec(query string, args ...any) (sql.Result, error)
}

func insertQueue(db execer, entry core.QueueEntrySnapshot, sortIndex int) error {
	_, err := db.Exec(`
INSERT INTO queue_entries(
	composite_key, feed_key, episode_key, identity_source,
	title, enclosure_url, duration_ms, sort_index, added_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		entry.CompositeKey(), entry.FeedKey.Raw, entry.EpisodeKey.Raw, string(entry.EpisodeKey.Source),
		entry.Title, nullString(entry.EnclosureURL), nullInt(entry.DurationMs), sortIndex, formatOptTime(entry.AddedAt))
	return err
}

func scanQueue(scanner interface {
	Scan(dest ...any) error
}) (core.QueueEntrySnapshot, error) {
	var (
		feedKey, episodeKey, source, title string
		enclosure, addedAt                 sql.NullString
		duration                           sql.NullInt64
		sortIndex                          int
	)
	if err := scanner.Scan(&feedKey, &episodeKey, &source, &title, &enclosure, &duration, &sortIndex, &addedAt); err != nil {
		return core.QueueEntrySnapshot{}, err
	}
	return core.QueueEntrySnapshot{
		FeedKey:      core.FeedKey{Raw: feedKey},
		EpisodeKey:   core.EpisodeKey{Raw: episodeKey, Source: core.EpisodeIdentitySource(source)},
		Title:        title,
		EnclosureURL: nullStringPtr(enclosure),
		DurationMs:   nullIntPtr(duration),
		SortIndex:    sortIndex,
		AddedAt:      nullTimePtr(addedAt),
	}, nil
}

func stampQueueEntry(entry *core.QueueEntrySnapshot) {
	if entry.AddedAt == nil {
		now := time.Now().UTC()
		entry.AddedAt = &now
	}
}

func nullInt(v *int) any {
	if v == nil {
		return nil
	}
	return *v
}

func nullIntPtr(v sql.NullInt64) *int {
	if !v.Valid {
		return nil
	}
	n := int(v.Int64)
	return &n
}

var _ core.QueueRepository = (*queueRepository)(nil)
