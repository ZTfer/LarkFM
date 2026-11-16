package playback

import (
	"fmt"
	"net"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/egoist/mygo/audio"
	_ "github.com/egoist/mygo/audio/mp3"
	_ "github.com/egoist/mygo/audio/vorbis"
)

// MyGoEngine plays local files or HTTP enclosures via MyGo audio streams.
// HTTP bodies are fetched progressively (play while downloading).
type MyGoEngine struct {
	mu     sync.Mutex
	player *audio.Player
	src    *progressiveSource // HTTP progressive body; nil for local files
	client *http.Client
}

// NewMyGoEngine builds the production audio engine.
func NewMyGoEngine() *MyGoEngine {
	return &MyGoEngine{
		// No overall Timeout: long enclosures must keep streaming;
		// Close cancels the request via progressiveSource context.
		client: &http.Client{
			Transport: &http.Transport{
				Proxy: http.ProxyFromEnvironment,
				DialContext: (&net.Dialer{
					Timeout:   30 * time.Second,
					KeepAlive: 30 * time.Second,
				}).DialContext,
				TLSHandshakeTimeout:   15 * time.Second,
				ResponseHeaderTimeout: 30 * time.Second,
				IdleConnTimeout:       90 * time.Second,
				ForceAttemptHTTP2:     true,
			},
		},
	}
}

func (e *MyGoEngine) Load(url string) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if err := e.closeLocked(); err != nil {
		return err
	}

	if strings.HasPrefix(url, "http://") || strings.HasPrefix(url, "https://") {
		src, err := openProgressive(e.client, url)
		if err != nil {
			return err
		}
		player, err := audio.OpenStream(src)
		if err != nil {
			_ = src.Close()
			return err
		}
		e.player = player
		e.src = src
		return nil
	}

	f, err := os.Open(url)
	if err != nil {
		return err
	}
	player, err := audio.OpenStream(f)
	if err != nil {
		_ = f.Close()
		return err
	}
	// OpenStream closes f with the player.
	e.player = player
	return nil
}

func (e *MyGoEngine) Play() error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.player == nil {
		return fmt.Errorf("no media loaded")
	}
	e.player.Play()
	return nil
}

func (e *MyGoEngine) Pause() error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.player == nil {
		return nil
	}
	e.player.Pause()
	return nil
}

func (e *MyGoEngine) SeekMs(positionMs int) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.player == nil {
		return fmt.Errorf("no media loaded")
	}
	if positionMs < 0 {
		positionMs = 0
	}
	e.player.Seek(time.Duration(positionMs) * time.Millisecond)
	return nil
}

func (e *MyGoEngine) PositionMs() int {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.player == nil {
		return 0
	}
	return int(e.player.Position() / time.Millisecond)
}

func (e *MyGoEngine) DurationMs() int {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.player == nil {
		return 0
	}
	return int(e.player.Duration() / time.Millisecond)
}

func (e *MyGoEngine) Playing() bool {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.player == nil {
		return false
	}
	return e.player.Playing()
}

// BufferedFraction returns how much of the HTTP body has arrived (0 if unknown).
func (e *MyGoEngine) BufferedFraction() float64 {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.src == nil {
		return 1
	}
	return e.src.Progress()
}

func (e *MyGoEngine) Close() error {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.closeLocked()
}

func (e *MyGoEngine) closeLocked() error {
	if e.player != nil {
		// Closes the progressive source / file via closingDecoder.
		e.player.Close()
		e.player = nil
	}
	if e.src != nil {
		// Idempotent if the player already closed it; covers Load failures.
		_ = e.src.Close()
		e.src = nil
	}
	return nil
}

var _ Engine = (*MyGoEngine)(nil)
