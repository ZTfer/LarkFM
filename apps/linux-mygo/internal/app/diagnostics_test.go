package app

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/playback"
)

func TestExportDiagnosticsOmitsFeedURLs(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "library.sqlite")
	s := NewServices(WithStorePath(path), WithEngine(playback.NewFakeEngine()))
	defer s.Close()
	s.Bootstrap()

	out, err := s.ExportDiagnostics()
	if err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(out)
	if err != nil {
		t.Fatal(err)
	}
	text := string(data)
	if !strings.Contains(text, "LarkFM Diagnostics") {
		t.Fatalf("body %s", text)
	}
	if strings.Contains(text, "http://") || strings.Contains(text, "https://") {
		t.Fatalf("diagnostics leaked URL: %s", text)
	}
	if !strings.Contains(text, "stage: L5") {
		t.Fatalf("missing stage: %s", text)
	}
}
