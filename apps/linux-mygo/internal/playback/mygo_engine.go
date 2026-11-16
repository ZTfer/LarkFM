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
	_ "github.com/egoist/mygo/audio/aac"
	_ "github.com/egoist/mygo/audio/flac"
	_ "github.com/egoist/mygo/audio/mp3"
	_ "github.com/egoist/mygo/audio/mp4"
	_ "github.com/egoist/mygo/audio/vorbis"
)

func init() {
	audio.SetLatency(audio.LatencyPlayback)
}

// MyGoEngine plays local files or HTTP enclosures via MyGo audio streams.
// HTTP bodies are fetched progressively (play while downloading).
type MyGoEngine struct {
	mu     sync.Mutex
	player *audio.Player
	src    *progressiveSource // HTTP progressive body; nil for local files
	client *http.Client
	cache  *playCache
	onEnd  func()

	warmURL string
	warmSrc *progressiveSource
	rate    float64
}

// NewMyGoEngine builds the production audio engine.
func NewMyGoEngine() *MyGoEngine {
	return &MyGoEngine{
		rate: 1,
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

// SetCacheDir enables on-disk playback cache under dir.
func (e *MyGoEngine) SetCacheDir(dir string) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if dir == "" {
		e.cache = nil
		return
	}
	e.cache = newPlayCache(dir)
}

func (e *MyGoEngine) Load(url string) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if err := e.closeCurrentLocked(); err != nil {
		return err
	}

	if strings.HasPrefix(url, "http://") || strings.HasPrefix(url, "https://") {
		return e.loadHTTPLocked(url)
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
	e.attachPlayerLocked(player)
	return nil
}

func (e *MyGoEngine) loadHTTPLocked(url string) error {
	if e.cache != nil {
		if f, ok := e.cache.Lookup(url); ok {
			player, err := audio.OpenStream(f)
			if err != nil {
				_ = f.Close()
			} else {
				e.attachPlayerLocked(player)
				return nil
			}
		}
	}

	if e.warmURL == url && e.warmSrc != nil {
		src := e.warmSrc
		e.warmSrc, e.warmURL = nil, ""
		player, err := audio.OpenStream(src)
		if err != nil {
			_ = src.Close()
			return err
		}
		e.src = src
		e.attachPlayerLocked(player)
		e.watchCacheLocked(url, src)
		return nil
	}
	e.dropWarmLocked()

	src, err := openProgressive(e.client, url)
	if err != nil {
		return err
	}
	player, err := audio.OpenStream(src)
	if err != nil {
		_ = src.Close()
		return err
	}
	e.src = src
	e.attachPlayerLocked(player)
	e.watchCacheLocked(url, src)
	return nil
}

func (e *MyGoEngine) attachPlayerLocked(player *audio.Player) {
	e.player = player
	rate := e.rate
	if rate <= 0 {
		rate = 1
	}
	player.SetSpeed(rate).SetPreservesPitch(true)
	fn := e.onEnd
	if fn != nil {
		player.OnEnd(fn)
	}
}

func (e *MyGoEngine) SetRate(rate float64) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if rate <= 0 {
		rate = 1
	}
	e.rate = rate
	if e.player != nil {
		e.player.SetSpeed(rate).SetPreservesPitch(true)
	}
}

func (e *MyGoEngine) watchCacheLocked(url string, src *progressiveSource) {
	if e.cache == nil || src == nil {
		return
	}
	cache := e.cache
	go func() {
		for {
			time.Sleep(500 * time.Millisecond)
			src.mu.Lock()
			done, err, part, n, size := src.done, src.err, src.part, src.n, src.size
			src.mu.Unlock()
			if !done {
				continue
			}
			if err != nil || part == "" {
				return
			}
			if size > 0 && n != size {
				return
			}
			_ = cache.StoreFile(url, part)
			return
		}
	}()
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

func (e *MyGoEngine) SetOnEnd(fn func()) {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.onEnd = fn
	if e.player != nil && fn != nil {
		e.player.OnEnd(fn)
	}
}

func (e *MyGoEngine) Buffering() bool {
	e.mu.Lock()
	src := e.src
	e.mu.Unlock()
	if src == nil {
		return false
	}
	return src.Starved()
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

func (e *MyGoEngine) Warm(url string) {
	if url == "" || (!strings.HasPrefix(url, "http://") && !strings.HasPrefix(url, "https://")) {
		return
	}
	e.mu.Lock()
	if e.warmURL == url && e.warmSrc != nil {
		e.mu.Unlock()
		return
	}
	e.dropWarmLocked()
	if e.cache != nil {
		if f, ok := e.cache.Lookup(url); ok {
			_ = f.Close()
			e.warmURL = url
			e.mu.Unlock()
			return
		}
	}
	client := e.client
	e.mu.Unlock()

	go func() {
		src, err := openProgressive(client, url)
		if err != nil {
			return
		}
		e.mu.Lock()
		defer e.mu.Unlock()
		if e.warmURL != "" && e.warmURL != url {
			_ = src.Close()
			return
		}
		// Another Warm raced; keep newest.
		if e.warmSrc != nil {
			_ = e.warmSrc.Close()
		}
		e.warmURL = url
		e.warmSrc = src
	}()

	e.mu.Lock()
	e.warmURL = url
	e.mu.Unlock()
}

func (e *MyGoEngine) DropWarm() {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.dropWarmLocked()
}

func (e *MyGoEngine) dropWarmLocked() {
	if e.warmSrc != nil {
		_ = e.warmSrc.Close()
		e.warmSrc = nil
	}
	e.warmURL = ""
}

func (e *MyGoEngine) Close() error {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.dropWarmLocked()
	return e.closeCurrentLocked()
}

func (e *MyGoEngine) closeCurrentLocked() error {
	if e.player != nil {
		e.player.Close()
		e.player = nil
	}
	if e.src != nil {
		_ = e.src.Close()
		e.src = nil
	}
	return nil
}

var _ Engine = (*MyGoEngine)(nil)
