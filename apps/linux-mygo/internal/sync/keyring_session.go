package sync

import (
	"encoding/json"
	"errors"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/platform"
)

const sessionAccount = "supabase-session"

// KeyringSessionStore keeps session tokens in the OS keyring (file fallback).
type KeyringSessionStore struct {
	Secrets platform.SecretStore
}

// NewKeyringSessionStore builds the default desktop session store.
func NewKeyringSessionStore() *KeyringSessionStore {
	return &KeyringSessionStore{Secrets: platform.NewSecretStore()}
}

func (s *KeyringSessionStore) Save(session Session) error {
	data, err := json.Marshal(session)
	if err != nil {
		return err
	}
	return s.Secrets.Set(sessionAccount, string(data))
}

func (s *KeyringSessionStore) Load() (*Session, error) {
	raw, err := s.Secrets.Get(sessionAccount)
	if err != nil {
		if errors.Is(err, platform.ErrSecretNotFound) {
			return nil, nil
		}
		return nil, err
	}
	if raw == "" {
		return nil, nil
	}
	var session Session
	if err := json.Unmarshal([]byte(raw), &session); err != nil {
		return nil, err
	}
	return &session, nil
}

func (s *KeyringSessionStore) Clear() error {
	return s.Secrets.Delete(sessionAccount)
}

var _ SessionStore = (*KeyringSessionStore)(nil)
