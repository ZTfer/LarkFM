package platform

import (
	"path/filepath"
	"testing"
)

func TestFileSecretStoreRoundTrip(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("LARKFM_DATA_DIR", dir)
	store := &fileSecretStore{}
	if err := store.Set("acct", "secret-value"); err != nil {
		t.Fatal(err)
	}
	got, err := store.Get("acct")
	if err != nil || got != "secret-value" {
		t.Fatalf("got %q err %v", got, err)
	}
	path, _ := store.path("acct")
	if filepath.Ext(path) != ".secret" {
		t.Fatalf("path %s", path)
	}
	if err := store.Delete("acct"); err != nil {
		t.Fatal(err)
	}
	if _, err := store.Get("acct"); err != ErrSecretNotFound {
		t.Fatalf("want not found, got %v", err)
	}
}
