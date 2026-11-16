package persistence

import (
	"database/sql"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

type downloadRepository struct {
	db *sql.DB
}

// Downloads returns the download jobs/assets repository.
func (s *Store) Downloads() core.DownloadRepository {
	return &downloadRepository{db: s.db}
}

func (r *downloadRepository) ListAssets() ([]core.DownloadAssetSnapshot, error) {
	rows, err := r.db.Query(`
SELECT composite_key, feed_key, episode_key, title, enclosure_url, relative_path, byte_size, is_valid, updated_at
FROM download_assets
ORDER BY updated_at DESC
`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	return scanAssets(rows)
}

func (r *downloadRepository) ListJobs() ([]core.DownloadJobSnapshot, error) {
	rows, err := r.db.Query(`
SELECT feed_key, episode_key, title, enclosure_url, status, progress, error_message, updated_at
FROM download_jobs
ORDER BY
	CASE status
		WHEN 'downloading' THEN 0
		WHEN 'pending' THEN 1
		WHEN 'paused' THEN 2
		WHEN 'failed' THEN 3
		ELSE 4
	END,
	updated_at DESC
`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	return scanJobs(rows)
}

func (r *downloadRepository) FetchAsset(feedKey core.FeedKey, episodeKey core.EpisodeKey) (*core.DownloadAssetSnapshot, error) {
	row := r.db.QueryRow(`
SELECT composite_key, feed_key, episode_key, title, enclosure_url, relative_path, byte_size, is_valid, updated_at
FROM download_assets WHERE composite_key = ?
`, feedKey.Raw+"|"+episodeKey.Raw)
	asset, err := scanAsset(row)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &asset, nil
}

func (r *downloadRepository) FetchJob(feedKey core.FeedKey, episodeKey core.EpisodeKey) (*core.DownloadJobSnapshot, error) {
	row := r.db.QueryRow(`
SELECT feed_key, episode_key, title, enclosure_url, status, progress, error_message, updated_at
FROM download_jobs WHERE composite_key = ?
`, feedKey.Raw+"|"+episodeKey.Raw)
	job, err := scanJob(row)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &job, nil
}

func (r *downloadRepository) UpsertJob(job core.DownloadJobSnapshot) error {
	now := job.UpdatedAt
	if now.IsZero() {
		now = time.Now().UTC()
	}
	_, err := r.db.Exec(`
INSERT INTO download_jobs(
	composite_key, feed_key, episode_key, title, enclosure_url, status, progress, error_message, updated_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(composite_key) DO UPDATE SET
	title = excluded.title,
	enclosure_url = excluded.enclosure_url,
	status = excluded.status,
	progress = excluded.progress,
	error_message = excluded.error_message,
	updated_at = excluded.updated_at
`, job.CompositeKey(), job.FeedKey.Raw, job.EpisodeKey.Raw, job.Title, job.EnclosureURL,
		string(job.Status), job.Progress, nullString(job.ErrorMessage), now.Format(time.RFC3339Nano))
	return err
}

func (r *downloadRepository) UpsertAsset(asset core.DownloadAssetSnapshot) error {
	now := asset.UpdatedAt
	if now.IsZero() {
		now = time.Now().UTC()
	}
	valid := 0
	if asset.IsValid {
		valid = 1
	}
	var size any
	if asset.ByteSize != nil {
		size = *asset.ByteSize
	}
	_, err := r.db.Exec(`
INSERT INTO download_assets(
	composite_key, feed_key, episode_key, title, enclosure_url, relative_path, byte_size, is_valid, updated_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(composite_key) DO UPDATE SET
	title = excluded.title,
	enclosure_url = excluded.enclosure_url,
	relative_path = excluded.relative_path,
	byte_size = excluded.byte_size,
	is_valid = excluded.is_valid,
	updated_at = excluded.updated_at
`, asset.CompositeKey(), asset.FeedKey.Raw, asset.EpisodeKey.Raw, asset.Title, asset.EnclosureURL,
		nullString(asset.RelativePath), size, valid, now.Format(time.RFC3339Nano))
	return err
}

func (r *downloadRepository) DeleteJob(feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
	_, err := r.db.Exec(`DELETE FROM download_jobs WHERE composite_key = ?`, feedKey.Raw+"|"+episodeKey.Raw)
	return err
}

func (r *downloadRepository) DeleteAsset(feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
	_, err := r.db.Exec(`DELETE FROM download_assets WHERE composite_key = ?`, feedKey.Raw+"|"+episodeKey.Raw)
	return err
}

func (r *downloadRepository) RemoveAllForFeed(feedKey core.FeedKey) error {
	if _, err := r.db.Exec(`DELETE FROM download_jobs WHERE feed_key = ?`, feedKey.Raw); err != nil {
		return err
	}
	_, err := r.db.Exec(`DELETE FROM download_assets WHERE feed_key = ?`, feedKey.Raw)
	return err
}

func (r *downloadRepository) ListCompletedAssetsByFeed(feedKey core.FeedKey) ([]core.DownloadAssetSnapshot, error) {
	rows, err := r.db.Query(`
SELECT a.composite_key, a.feed_key, a.episode_key, a.title, a.enclosure_url, a.relative_path, a.byte_size, a.is_valid, a.updated_at
FROM download_assets a
LEFT JOIN episodes e ON e.composite_key = a.composite_key
WHERE a.feed_key = ? AND a.is_valid = 1
ORDER BY e.pub_date DESC, a.updated_at DESC
`, feedKey.Raw)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	return scanAssets(rows)
}

func (r *downloadRepository) ListPlayedValidAssets() ([]core.DownloadAssetSnapshot, error) {
	rows, err := r.db.Query(`
SELECT a.composite_key, a.feed_key, a.episode_key, a.title, a.enclosure_url, a.relative_path, a.byte_size, a.is_valid, a.updated_at
FROM download_assets a
JOIN episode_states s ON s.composite_key = a.composite_key
WHERE a.is_valid = 1 AND s.is_completed = 1
ORDER BY a.updated_at DESC
`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	return scanAssets(rows)
}

type scannable interface {
	Scan(dest ...any) error
}

func scanJob(row scannable) (core.DownloadJobSnapshot, error) {
	var feedKey, ek, title, enc, status, updated string
	var progress float64
	var errMsg sql.NullString
	if err := row.Scan(&feedKey, &ek, &title, &enc, &status, &progress, &errMsg, &updated); err != nil {
		return core.DownloadJobSnapshot{}, err
	}
	upd, err := parseTime(updated)
	if err != nil {
		return core.DownloadJobSnapshot{}, err
	}
	return core.DownloadJobSnapshot{
		FeedKey:      core.FeedKey{Raw: feedKey},
		EpisodeKey:   core.EpisodeKey{Raw: ek},
		Title:        title,
		EnclosureURL: enc,
		Status:       core.DownloadJobStatus(status),
		Progress:     progress,
		ErrorMessage: nullStringPtr(errMsg),
		UpdatedAt:    upd,
	}, nil
}

func scanJobs(rows *sql.Rows) ([]core.DownloadJobSnapshot, error) {
	var out []core.DownloadJobSnapshot
	for rows.Next() {
		job, err := scanJob(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, job)
	}
	return out, rows.Err()
}

func scanAsset(row scannable) (core.DownloadAssetSnapshot, error) {
	var composite, feedKey, ek, title, enc, updated string
	var rel sql.NullString
	var size sql.NullInt64
	var valid int
	if err := row.Scan(&composite, &feedKey, &ek, &title, &enc, &rel, &size, &valid, &updated); err != nil {
		return core.DownloadAssetSnapshot{}, err
	}
	upd, err := parseTime(updated)
	if err != nil {
		return core.DownloadAssetSnapshot{}, err
	}
	var byteSize *int64
	if size.Valid {
		v := size.Int64
		byteSize = &v
	}
	return core.DownloadAssetSnapshot{
		FeedKey:      core.FeedKey{Raw: feedKey},
		EpisodeKey:   core.EpisodeKey{Raw: ek},
		Title:        title,
		EnclosureURL: enc,
		RelativePath: nullStringPtr(rel),
		ByteSize:     byteSize,
		IsValid:      valid != 0,
		UpdatedAt:    upd,
	}, nil
}

func scanAssets(rows *sql.Rows) ([]core.DownloadAssetSnapshot, error) {
	var out []core.DownloadAssetSnapshot
	for rows.Next() {
		asset, err := scanAsset(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, asset)
	}
	return out, rows.Err()
}

var _ core.DownloadRepository = (*downloadRepository)(nil)
