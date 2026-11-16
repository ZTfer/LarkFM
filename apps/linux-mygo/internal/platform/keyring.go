package platform

import (
	"bytes"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
)

const keyringService = "studio.mellowbit.larkfm"

// ErrSecretNotFound means no secret is stored for the account.
var ErrSecretNotFound = errors.New("secret not found")

// SecretStore persists small credentials out of the SQLite library.
type SecretStore interface {
	Set(account, secret string) error
	Get(account string) (string, error)
	Delete(account string) error
}

// NewSecretStore prefers OS keyring; falls back to a 0600 file under DataDir.
func NewSecretStore() SecretStore {
	if runtime.GOOS == "darwin" {
		if _, err := exec.LookPath("security"); err == nil {
			return &macKeyring{}
		}
	}
	if runtime.GOOS == "linux" {
		if _, err := exec.LookPath("secret-tool"); err == nil {
			return &linuxSecretTool{}
		}
	}
	return &fileSecretStore{}
}

type macKeyring struct{}

func (m *macKeyring) Set(account, secret string) error {
	_ = m.Delete(account)
	cmd := exec.Command("security", "add-generic-password",
		"-a", account, "-s", keyringService, "-w", secret, "-U")
	out, err := cmd.CombinedOutput()
	if err != nil {
		return fmt.Errorf("keychain set: %w (%s)", err, strings.TrimSpace(string(out)))
	}
	return nil
}

func (m *macKeyring) Get(account string) (string, error) {
	cmd := exec.Command("security", "find-generic-password",
		"-a", account, "-s", keyringService, "-w")
	out, err := cmd.Output()
	if err != nil {
		return "", ErrSecretNotFound
	}
	return strings.TrimSpace(string(out)), nil
}

func (m *macKeyring) Delete(account string) error {
	cmd := exec.Command("security", "delete-generic-password",
		"-a", account, "-s", keyringService)
	_ = cmd.Run()
	return nil
}

type linuxSecretTool struct{}

func (l *linuxSecretTool) Set(account, secret string) error {
	cmd := exec.Command("secret-tool", "store", "--label", "LarkFM session",
		"service", keyringService, "account", account)
	cmd.Stdin = strings.NewReader(secret)
	out, err := cmd.CombinedOutput()
	if err != nil {
		return fmt.Errorf("secret-tool store: %w (%s)", err, strings.TrimSpace(string(out)))
	}
	return nil
}

func (l *linuxSecretTool) Get(account string) (string, error) {
	cmd := exec.Command("secret-tool", "lookup",
		"service", keyringService, "account", account)
	out, err := cmd.Output()
	if err != nil {
		return "", ErrSecretNotFound
	}
	return string(bytes.TrimSpace(out)), nil
}

func (l *linuxSecretTool) Delete(account string) error {
	cmd := exec.Command("secret-tool", "clear",
		"service", keyringService, "account", account)
	_ = cmd.Run()
	return nil
}

type fileSecretStore struct{}

func (f *fileSecretStore) path(account string) (string, error) {
	dir, err := DataDir()
	if err != nil {
		return "", err
	}
	safe := strings.Map(func(r rune) rune {
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') || r == '-' || r == '_' {
			return r
		}
		return '_'
	}, account)
	return filepath.Join(dir, "secrets", safe+".secret"), nil
}

func (f *fileSecretStore) Set(account, secret string) error {
	path, err := f.path(account)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	return os.WriteFile(path, []byte(secret), 0o600)
}

func (f *fileSecretStore) Get(account string) (string, error) {
	path, err := f.path(account)
	if err != nil {
		return "", err
	}
	data, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			return "", ErrSecretNotFound
		}
		return "", err
	}
	return string(data), nil
}

func (f *fileSecretStore) Delete(account string) error {
	path, err := f.path(account)
	if err != nil {
		return err
	}
	err = os.Remove(path)
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	return nil
}
