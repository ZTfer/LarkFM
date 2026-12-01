package feeds

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestFetcherOKErrorAndTooLarge(t *testing.T) {
	ok := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("User-Agent") == "" {
			t.Error("missing UA")
		}
		_, _ = w.Write([]byte("<rss/>"))
	}))
	defer ok.Close()
	f := NewFetcher()
	f.AllowPrivate = true
	f.Client = ok.Client()
	res, err := f.Fetch(context.Background(), ok.URL)
	if err != nil || !strings.Contains(string(res.Body), "rss") {
		t.Fatalf("%v %v", res, err)
	}

	bad := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, "x", 500)
	}))
	defer bad.Close()
	f.Client = bad.Client()
	if _, err := f.Fetch(context.Background(), bad.URL); err == nil {
		t.Fatal("expected http error")
	}

	huge := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte("0123456789"))
	}))
	defer huge.Close()
	f.Client = huge.Client()
	f.MaxBytes = 4
	if _, err := f.Fetch(context.Background(), huge.URL); err == nil {
		t.Fatal("expected size error")
	}
}
