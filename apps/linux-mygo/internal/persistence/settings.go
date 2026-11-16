package persistence

import (
	"database/sql"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

type settingsRepository struct {
	db *sql.DB
}

func (r *settingsRepository) Get(key string) (string, bool, error) {
	var value string
	err := r.db.QueryRow(`SELECT value FROM app_settings WHERE key = ?`, key).Scan(&value)
	if err == sql.ErrNoRows {
		return "", false, nil
	}
	if err != nil {
		return "", false, err
	}
	return value, true, nil
}

func (r *settingsRepository) Set(key string, value string) error {
	_, err := r.db.Exec(`
INSERT INTO app_settings(key, value) VALUES (?, ?)
ON CONFLICT(key) DO UPDATE SET value = excluded.value
`, key, value)
	return err
}

var _ core.SettingsRepository = (*settingsRepository)(nil)
