package playback

import (
	"fmt"
	"io"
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
type MyGoEngine struct {
	mu       sync.Mutex
	player   *audio.Player
	tempPath string
	client   *http.Client
}

// NewMyGoEngine builds the production audio engine.
func NewMyGoEngine() *MyGoEngine {
	return &MyGoEngine{
		client: &http.Client{Timeout: 2 * time.Minute},
	}
}

func (e *MyGoEngine) Load(url string) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if err := e.closeLocked(); err != nil {
		return err
	}

	path := url
	cleanup := false
	if strings.HasPrefix(url, "http://") || strings.HasPrefix(url, "https://") {
		tmp, err := e.download(url)
		if err != nil {
			return err
		}
		path = tmp
		cleanup = true
	}

	f, err := os.Open(path)
	if err != nil {
		if cleanup {
			_ = os.Remove(path)
		}
		return err
	}
	player, err := audio.OpenStream(f)
	if err != nil {
		_ = f.Close()
		if cleanup {
			_ = os.Remove(path)
		}
		return err
	}
	e.player = player
	if cleanup {
		e.tempPath = path
	}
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

func (e *MyGoEngine) Close() error {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.closeLocked()
}

func (e *MyGoEngine) closeLocked() error {
	if e.player != nil {
		e.player.Close()
		e.player = nil
	}
	if e.tempPath != "" {
		_ = os.Remove(e.tempPath)
		e.tempPath = ""
	}
	return nil
}

func (e *MyGoEngine) download(url string) (string, error) {
	resp, err := e.client.Get(url)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return "", fmt.Errorf("http %d", resp.StatusCode)
	}
	f, err := os.CreateTemp("", "larkfm-audio-*")
	if err != nil {
		return "", err
	}
	path := f.Name()
	if _, err := io.Copy(f, resp.Body); err != nil {
		_ = f.Close()
		_ = os.Remove(path)
		return "", err
	}
	if err := f.Close(); err != nil {
		_ = os.Remove(path)
		return "", err
	}
	return path, nil
}

var _ Engine = (*MyGoEngine)(nil)
