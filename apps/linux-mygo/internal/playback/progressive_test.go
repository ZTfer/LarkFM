package playback

import (
	"io"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"
)

func TestProgressiveReadBeforeFullyDownloaded(t *testing.T) {
	const total = 256 * 1024
	payload := make([]byte, total)
	for i := range payload {
		payload[i] = byte(i)
	}

	var started atomic.Bool
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Length", "262144")
		w.WriteHeader(http.StatusOK)
		started.Store(true)
		_, _ = w.Write(payload[:64*1024])
		if f, ok := w.(http.Flusher); ok {
			f.Flush()
		}
		time.Sleep(80 * time.Millisecond)
		_, _ = w.Write(payload[64*1024:])
	}))
	defer srv.Close()

	src, err := openProgressive(srv.Client(), srv.URL)
	if err != nil {
		t.Fatal(err)
	}
	defer src.Close()

	if !started.Load() {
		t.Fatal("handler never started")
	}
	if src.available() >= total {
		t.Fatalf("expected partial body before sleep finished, got %d", src.available())
	}

	buf := make([]byte, 1024)
	n, err := src.Read(buf)
	if err != nil {
		t.Fatal(err)
	}
	if n == 0 {
		t.Fatal("expected early read bytes")
	}
	for i := 0; i < n; i++ {
		if buf[i] != byte(i) {
			t.Fatalf("byte %d: got %d", i, buf[i])
		}
	}
}

func TestProgressiveSeekPastBufferedWaits(t *testing.T) {
	const total = 128 * 1024
	payload := make([]byte, total)
	for i := range payload {
		payload[i] = byte(i % 251)
	}

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Length", "131072")
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write(payload[:16*1024])
		if f, ok := w.(http.Flusher); ok {
			f.Flush()
		}
		time.Sleep(50 * time.Millisecond)
		_, _ = w.Write(payload[16*1024:])
	}))
	defer srv.Close()

	src, err := openProgressive(srv.Client(), srv.URL)
	if err != nil {
		t.Fatal(err)
	}
	defer src.Close()

	if _, err := src.Seek(100*1024, io.SeekStart); err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, 64)
	n, err := src.Read(buf)
	if err != nil {
		t.Fatal(err)
	}
	if n != 64 {
		t.Fatalf("n=%d", n)
	}
	for i := 0; i < n; i++ {
		want := byte((100*1024 + i) % 251)
		if buf[i] != want {
			t.Fatalf("offset %d: got %d want %d", 100*1024+i, buf[i], want)
		}
	}
}

func TestProgressiveCloseCancelsWaiters(t *testing.T) {
	block := make(chan struct{})
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("ID3\x00\x00\x00\x00\x00\x00\x00abcdefgh"))
		if f, ok := w.(http.Flusher); ok {
			f.Flush()
		}
		<-block
	}))
	defer srv.Close()
	defer close(block)

	src, err := openProgressive(srv.Client(), srv.URL)
	if err != nil {
		t.Fatal(err)
	}

	done := make(chan error, 1)
	go func() {
		_, err := src.Seek(1<<30, io.SeekStart)
		if err != nil {
			done <- err
			return
		}
		buf := make([]byte, 1)
		_, err = src.Read(buf)
		done <- err
	}()

	time.Sleep(20 * time.Millisecond)
	_ = src.Close()

	select {
	case err := <-done:
		if err == nil {
			t.Fatal("expected error after close")
		}
	case <-time.After(2 * time.Second):
		t.Fatal("Read did not unblock after Close")
	}
}

func TestProgressiveHTTPError(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, "nope", http.StatusNotFound)
	}))
	defer srv.Close()

	_, err := openProgressive(srv.Client(), srv.URL)
	if err == nil {
		t.Fatal("expected http error")
	}
}
