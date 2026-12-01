package downloads

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

func TestTransportDownloadFreshAndResume(t *testing.T) {
	var sawRange bool
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Range") != "" {
			sawRange = true
			w.Header().Set("Content-Range", "bytes 4-7/8")
			w.Header().Set("Content-Length", "4")
			w.WriteHeader(http.StatusPartialContent)
			_, _ = w.Write([]byte("EFGH"))
			return
		}
		w.Header().Set("Content-Length", "8")
		_, _ = w.Write([]byte("ABCDEFGH"))
	}))
	defer srv.Close()

	tr := &Transport{Client: srv.Client(), AllowPrivate: true}
	dest := filepath.Join(t.TempDir(), "a.bin")
	var last float64
	if err := tr.Download(context.Background(), srv.URL, dest, func(p float64) { last = p }); err != nil {
		t.Fatal(err)
	}
	data, _ := os.ReadFile(dest)
	if string(data) != "ABCDEFGH" || last != 1 {
		t.Fatalf("%q progress %v", data, last)
	}

	partial := filepath.Join(t.TempDir(), "b.bin")
	if err := os.WriteFile(partial, []byte("ABCD"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := tr.Download(context.Background(), srv.URL, partial, nil); err != nil {
		t.Fatal(err)
	}
	if !sawRange {
		t.Fatal("expected Range resume")
	}
	data, _ = os.ReadFile(partial)
	if string(data) != "ABCDEFGH" {
		t.Fatalf("resumed %q", data)
	}
}

func TestTransportHTTPErrorAndRestartWhenRangeIgnored(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, "no", http.StatusNotFound)
	}))
	defer srv.Close()
	tr := &Transport{Client: srv.Client(), AllowPrivate: true}
	if err := tr.Download(context.Background(), srv.URL, filepath.Join(t.TempDir(), "x"), nil); err == nil {
		t.Fatal("expected http error")
	}

	restart := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Ignore Range; full body.
		w.Header().Set("Content-Length", "3")
		_, _ = w.Write([]byte("xyz"))
	}))
	defer restart.Close()
	dest := filepath.Join(t.TempDir(), "y.bin")
	_ = os.WriteFile(dest, []byte("old"), 0o644)
	tr2 := &Transport{Client: restart.Client(), AllowPrivate: true}
	if err := tr2.Download(context.Background(), restart.URL, dest, nil); err != nil {
		t.Fatal(err)
	}
	data, _ := os.ReadFile(dest)
	if string(data) != "xyz" {
		t.Fatalf("%q", data)
	}
}
