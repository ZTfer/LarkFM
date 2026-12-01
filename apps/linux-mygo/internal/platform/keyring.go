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

// lookPath / run* are overridable in tests (fake OS keyring CLIs).
var (
	lookPath    = exec.LookPath
	runCombined = func(name string, args []string, stdin string) ([]byte, error) {
		cmd := exec.Command(name, args...)
		if stdin != "" {
			cmd.Stdin = strings.NewReader(stdin)
		}
		return cmd.CombinedOutput()
	}
	runOutput = func(name string, args []string) ([]byte, error) {
		return exec.Command(name, args...).Output()
	}
	runQuiet = func(name string, args []string) error {
		return exec.Command(name, args...).Run()
	}
)

// NewSecretStore requires an OS keyring for new credentials.
func NewSecretStore() SecretStore {
	if runtime.GOOS == "darwin" {
		if _, err := lookPath("security"); err == nil {
			return &migratingSecretStore{secure: &macKeyring{}}
		}
	}
	if runtime.GOOS == "linux" {
		if _, err := lookPath("secret-tool"); err == nil {
			return &migratingSecretStore{secure: &linuxSecretTool{}}
		}
	}
	return &migratingSecretStore{}
}

type migratingSecretStore struct {
	secure SecretStore
	legacy fileSecretStore
}

var errKeyringUnavailable = errors.New("system keyring unavailable; enable a desktop secret service to sign in")

func (s *migratingSecretStore) Set(account, secret string) error {
	if s.secure == nil {
		return errKeyringUnavailable
	}
	if err := s.secure.Set(account, secret); err != nil {
		return err
	}
	return s.legacy.Delete(account)
}

func (s *migratingSecretStore) Get(account string) (string, error) {
	if s.secure == nil {
		_, err := s.legacy.Get(account)
		if errors.Is(err, ErrSecretNotFound) {
			return "", err
		}
		return "", errKeyringUnavailable
	}
	value, err := s.secure.Get(account)
	if !errors.Is(err, ErrSecretNotFound) {
		return value, err
	}
	value, err = s.legacy.Get(account)
	if err != nil {
		return "", err
	}
	if err := s.Set(account, value); err != nil {
		return "", err
	}
	return value, nil
}

func (s *migratingSecretStore) Delete(account string) error {
	var err error
	if s.secure != nil {
		err = s.secure.Delete(account)
	}
	return errors.Join(err, s.legacy.Delete(account))
}

type macKeyring struct{}

func (m *macKeyring) Set(account, secret string) error {
	_ = m.Delete(account)
	// Pass the secret via stdin to `security -i` so it never appears in argv.
	script := fmt.Sprintf(
		"add-generic-password -a %s -s %s -w %s -U\n",
		shellQuote(account), shellQuote(keyringService), shellQuote(secret),
	)
	out, err := runCombined("security", []string{"-i"}, script)
	if err != nil {
		return fmt.Errorf("keychain set: %w (%s)", err, strings.TrimSpace(string(out)))
	}
	return nil
}

func shellQuote(s string) string {
	return "'" + strings.ReplaceAll(s, "'", `'\''`) + "'"
}

func (m *macKeyring) Get(account string) (string, error) {
	out, err := runOutput("security", []string{
		"find-generic-password", "-a", account, "-s", keyringService, "-w",
	})
	if err != nil {
		return "", ErrSecretNotFound
	}
	return strings.TrimSpace(string(out)), nil
}

func (m *macKeyring) Delete(account string) error {
	_ = runQuiet("security", []string{
		"delete-generic-password", "-a", account, "-s", keyringService,
	})
	return nil
}

type linuxSecretTool struct{}

func (l *linuxSecretTool) Set(account, secret string) error {
	out, err := runCombined("secret-tool", []string{
		"store", "--label", "LarkFM session",
		"service", keyringService, "account", account,
	}, secret)
	if err != nil {
		return fmt.Errorf("secret-tool store: %w (%s)", err, strings.TrimSpace(string(out)))
	}
	return nil
}

func (l *linuxSecretTool) Get(account string) (string, error) {
	out, err := runOutput("secret-tool", []string{
		"lookup", "service", keyringService, "account", account,
	})
	if err != nil {
		return "", ErrSecretNotFound
	}
	return string(bytes.TrimSpace(out)), nil
}

func (l *linuxSecretTool) Delete(account string) error {
	_ = runQuiet("secret-tool", []string{
		"clear", "service", keyringService, "account", account,
	})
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
