package platform

import (
	"errors"
	"strings"
	"testing"
)

func TestMacKeyringWithFakeExec(t *testing.T) {
	prevLook, prevCombined, prevOutput, prevQuiet := lookPath, runCombined, runOutput, runQuiet
	t.Cleanup(func() {
		lookPath, runCombined, runOutput, runQuiet = prevLook, prevCombined, prevOutput, prevQuiet
	})

	store := map[string]string{}
	lookPath = func(file string) (string, error) {
		if file == "security" {
			return "/bin/security", nil
		}
		return "", errors.New("not found")
	}
	runCombined = func(name string, args []string, stdin string) ([]byte, error) {
		if name != "security" {
			return nil, errors.New("unexpected")
		}
		if len(args) == 1 && args[0] == "-i" {
			acct := extractFlag(stdin, "-a")
			secret := extractFlag(stdin, "-w")
			if acct == "" || secret == "" {
				return nil, errors.New("bad script")
			}
			store[acct] = secret
			return nil, nil
		}
		return nil, errors.New("boom")
	}
	runOutput = func(name string, args []string) ([]byte, error) {
		acct := argAfter(args, "-a")
		if v, ok := store[acct]; ok {
			return []byte(v + "\n"), nil
		}
		return nil, errors.New("missing")
	}
	runQuiet = func(name string, args []string) error {
		acct := argAfter(args, "-a")
		delete(store, acct)
		return nil
	}

	m := &macKeyring{}
	if err := m.Set("acct", "secret"); err != nil {
		t.Fatal(err)
	}
	got, err := m.Get("acct")
	if err != nil || got != "secret" {
		t.Fatalf("%q %v", got, err)
	}
	if err := m.Delete("acct"); err != nil {
		t.Fatal(err)
	}
	if _, err := m.Get("acct"); err != ErrSecretNotFound {
		t.Fatalf("want not found, got %v", err)
	}
	// Set failure path
	runCombined = func(name string, args []string, stdin string) ([]byte, error) {
		return []byte("denied"), errors.New("fail")
	}
	if err := m.Set("x", "y"); err == nil {
		t.Fatal("expected set error")
	}
}

func TestLinuxSecretToolWithFakeExec(t *testing.T) {
	prevCombined, prevOutput, prevQuiet := runCombined, runOutput, runQuiet
	t.Cleanup(func() {
		runCombined, runOutput, runQuiet = prevCombined, prevOutput, prevQuiet
	})
	store := map[string]string{}
	runCombined = func(name string, args []string, stdin string) ([]byte, error) {
		acct := argAfter(args, "account")
		store[acct] = stdin
		return nil, nil
	}
	runOutput = func(name string, args []string) ([]byte, error) {
		acct := argAfter(args, "account")
		if v, ok := store[acct]; ok {
			return []byte(v), nil
		}
		return nil, errors.New("missing")
	}
	runQuiet = func(name string, args []string) error {
		acct := argAfter(args, "account")
		delete(store, acct)
		return nil
	}

	l := &linuxSecretTool{}
	if err := l.Set("a", "v"); err != nil {
		t.Fatal(err)
	}
	got, err := l.Get("a")
	if err != nil || got != "v" {
		t.Fatalf("%q %v", got, err)
	}
	_ = l.Delete("a")
	if _, err := l.Get("a"); err != ErrSecretNotFound {
		t.Fatal(err)
	}
	runCombined = func(name string, args []string, stdin string) ([]byte, error) {
		return []byte("no"), errors.New("fail")
	}
	if err := l.Set("a", "v"); err == nil {
		t.Fatal("expected error")
	}
}

func TestNewSecretStorePrefersOSToolsWhenPresent(t *testing.T) {
	prev := lookPath
	t.Cleanup(func() { lookPath = prev })
	lookPath = func(file string) (string, error) {
		return "/usr/bin/" + file, nil
	}
	store := NewSecretStore().(*migratingSecretStore)
	switch store.secure.(type) {
	case *macKeyring, *linuxSecretTool, nil:
	default:
		t.Fatalf("unexpected %T", store.secure)
	}
	lookPath = func(string) (string, error) { return "", errors.New("missing") }
	t.Setenv("LARKFM_DATA_DIR", t.TempDir())
	store = NewSecretStore().(*migratingSecretStore)
	if err := store.Set("account", "token"); !errors.Is(err, errKeyringUnavailable) {
		t.Fatalf("expected missing keyring error, got %v", err)
	}
	if _, err := store.legacy.Get("account"); !errors.Is(err, ErrSecretNotFound) {
		t.Fatalf("a missing keyring must not create a plaintext token: %v", err)
	}
}

func argAfter(args []string, flag string) string {
	for i, a := range args {
		if a == flag && i+1 < len(args) {
			return args[i+1]
		}
	}
	return ""
}

func extractFlag(script, flag string) string {
	parts := strings.Fields(script)
	for i, p := range parts {
		if p == flag && i+1 < len(parts) {
			return strings.Trim(parts[i+1], "'")
		}
	}
	return ""
}
