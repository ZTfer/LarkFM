package persistence

import (
	"database/sql"
	"strings"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

type searchRepository struct {
	db *sql.DB
}

// Search returns LocalSearcher for this store.
func (s *Store) Search() core.LocalSearcher {
	return &searchRepository{db: s.db}
}

func (r *searchRepository) Search(query string, limit int) (core.SearchResult, error) {
	q := strings.TrimSpace(query)
	if q == "" {
		return core.SearchResult{}, nil
	}
	if limit <= 0 {
		limit = 50
	}
	pattern := "%" + escapeLike(q) + "%"

	podcasts, err := r.searchPodcasts(pattern, limit)
	if err != nil {
		return core.SearchResult{}, err
	}
	episodes, err := r.searchEpisodes(pattern, limit)
	if err != nil {
		return core.SearchResult{}, err
	}
	return core.SearchResult{Podcasts: podcasts, Episodes: episodes}, nil
}

func (r *searchRepository) searchPodcasts(pattern string, limit int) ([]core.SearchHit, error) {
	rows, err := r.db.Query(`
SELECT f.feed_key, f.title, f.author
FROM feeds f
WHERE f.title LIKE ? ESCAPE '\' COLLATE NOCASE
ORDER BY f.title ASC
LIMIT ?
`, pattern, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var out []core.SearchHit
	for rows.Next() {
		var feedKey, title string
		var author sql.NullString
		if err := rows.Scan(&feedKey, &title, &author); err != nil {
			return nil, err
		}
		out = append(out, core.SearchHit{
			Kind:     core.SearchHitPodcast,
			FeedKey:  core.FeedKey{Raw: feedKey},
			Title:    title,
			Subtitle: nullStringPtr(author),
		})
	}
	return out, rows.Err()
}

func (r *searchRepository) searchEpisodes(pattern string, limit int) ([]core.SearchHit, error) {
	rows, err := r.db.Query(`
SELECT e.feed_key, e.episode_key, e.identity_source, e.title, f.title, e.enclosure_url, e.duration_ms
FROM episodes e
JOIN feeds f ON f.feed_key = e.feed_key
WHERE e.title LIKE ? ESCAPE '\' COLLATE NOCASE
ORDER BY e.pub_date DESC, e.title ASC
LIMIT ?
`, pattern, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var out []core.SearchHit
	for rows.Next() {
		var feedKey, ek, source, title, feedTitle string
		var enc sql.NullString
		var duration sql.NullInt64
		if err := rows.Scan(&feedKey, &ek, &source, &title, &feedTitle, &enc, &duration); err != nil {
			return nil, err
		}
		epKey := core.EpisodeKey{Raw: ek, Source: core.EpisodeIdentitySource(source)}
		var dur *int
		if duration.Valid {
			v := int(duration.Int64)
			dur = &v
		}
		ft := feedTitle
		out = append(out, core.SearchHit{
			Kind:         core.SearchHitEpisode,
			FeedKey:      core.FeedKey{Raw: feedKey},
			EpisodeKey:   &epKey,
			Title:        title,
			Subtitle:     &ft,
			EnclosureURL: nullStringPtr(enc),
			DurationMs:   dur,
		})
	}
	return out, rows.Err()
}

func escapeLike(s string) string {
	replacer := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`)
	return replacer.Replace(s)
}

var _ core.LocalSearcher = (*searchRepository)(nil)
