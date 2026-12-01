package persistence

import (
	"database/sql"
	"fmt"
	"os"
	"path/filepath"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"

	_ "modernc.org/sqlite"
)

// Store is the SQLite-backed persistence root for one library file.
type Store struct {
	db *sql.DB
}

// Open opens (or creates) a library database at path and migrates it.
func Open(path string) (*Store, error) {
	if path == "" {
		return nil, &core.StoreError{Op: "open", Err: fmt.Errorf("empty path")}
	}
	if path != ":memory:" {
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			return nil, &core.StoreError{Op: "mkdir", Err: err}
		}
	}

	db, err := sql.Open("sqlite", path)
	if err != nil {
		return nil, &core.StoreError{Op: "open", Err: err}
	}
	db.SetMaxOpenConns(1)

	if _, err := db.Exec(`PRAGMA foreign_keys = ON`); err != nil {
		_ = db.Close()
		return nil, &core.StoreError{Op: "pragma", Err: err}
	}

	s := &Store{db: db}
	if err := s.migrate(); err != nil {
		_ = db.Close()
		return nil, &core.StoreError{Op: "migrate", Err: err}
	}
	return s, nil
}

// OpenMemory opens an in-memory library (tests).
func OpenMemory() (*Store, error) {
	return Open(":memory:")
}

// Close releases the database handle.
func (s *Store) Close() error {
	if s == nil || s.db == nil {
		return nil
	}
	err := s.db.Close()
	s.db = nil
	return err
}

// Subscriptions returns the subscription repository bound to this store.
func (s *Store) Subscriptions() core.SubscriptionRepository {
	return &subscriptionRepository{db: s.db}
}

// EpisodeStates returns the progress repository bound to this store.
func (s *Store) EpisodeStates() core.EpisodeStateRepository {
	return &episodeStateRepository{db: s.db}
}

// Queue returns the play-queue repository.
func (s *Store) Queue() core.QueueRepository {
	return &queueRepository{db: s.db}
}

// Favorites returns the favorites repository.
func (s *Store) Favorites() core.FavoriteRepository {
	return &favoriteRepository{db: s.db}
}

// History returns the listening-history repository.
func (s *Store) History() core.ListeningHistoryRepository {
	return &historyRepository{db: s.db}
}

// Settings returns the key/value settings repository.
func (s *Store) Settings() core.SettingsRepository {
	return &settingsRepository{db: s.db}
}

func (s *Store) migrate() error {
	if _, err := s.db.Exec(`
CREATE TABLE IF NOT EXISTS schema_migrations (
	version INTEGER PRIMARY KEY NOT NULL,
	applied_at TEXT NOT NULL
)`); err != nil {
		return err
	}

	var current int
	err := s.db.QueryRow(`SELECT COALESCE(MAX(version), 0) FROM schema_migrations`).Scan(&current)
	if err != nil {
		return err
	}

	for current < SchemaVersion {
		next := current + 1
		tx, err := s.db.Begin()
		if err != nil {
			return err
		}
		var sqlBody string
		switch next {
		case 1:
			sqlBody = schemaV1
		case 2:
			sqlBody = schemaV2
		case 3:
			sqlBody = schemaV3
		case 4:
			sqlBody = schemaV4
		case 5:
			sqlBody = schemaV5
		case 6:
			sqlBody = schemaV6
		case 7:
			sqlBody = schemaV7
		case 8:
			sqlBody = schemaV8
		default:
			_ = tx.Rollback()
			return fmt.Errorf("unknown schema version %d", next)
		}
		if _, err := tx.Exec(sqlBody); err != nil {
			_ = tx.Rollback()
			return err
		}
		if _, err := tx.Exec(
			`INSERT INTO schema_migrations(version, applied_at) VALUES (?, datetime('now'))`,
			next,
		); err != nil {
			_ = tx.Rollback()
			return err
		}
		if err := tx.Commit(); err != nil {
			return err
		}
		current = next
	}
	return nil
}
