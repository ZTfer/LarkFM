package playback

import (
	"context"
	"fmt"
	"net"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/netpolicy"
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

	loadCancel   context.CancelFunc
	loadGen      uint64
	warmCancel   context.CancelFunc
	warmGen      uint64
	allowPrivate bool
	warmURL      string
	warmSrc      *progressiveSource
	rate         float64
}

// NewMyGoEngine builds the production audio engine.
func NewMyGoEngine() *MyGoEngine {
	return &MyGoEngine{
		rate: 1,
		client: &http.Client{
			CheckRedirect: func(req *http.Request, via []*http.Request) error {
				if len(via) >= 10 {
					return fmt.Errorf("too many redirects")
				}
				return netpolicy.ValidateURL(req.URL)
			},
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
	return e.load(context.Background(), url)
}

func (e *MyGoEngine) load(parent context.Context, url string) error {
	isRemote := strings.HasPrefix(url, "http://") || strings.HasPrefix(url, "https://")
	if isRemote && !e.allowPrivate {
		if err := netpolicy.Validate(url); err != nil {
			return err
		}
	}

	e.mu.Lock()
	if err := parent.Err(); err != nil {
		e.mu.Unlock()
		return err
	}
	e.cancelLoadLocked()
	_ = e.closeCurrentLocked()
	ctx, cancel := context.WithCancel(parent)
	e.loadCancel = cancel
	gen := e.loadGen
	cache := e.cache
	var src *progressiveSource
	if isRemote && e.warmURL == url && e.warmSrc != nil {
		src = e.warmSrc
		e.warmSrc, e.warmCancel, e.warmURL = nil, nil, ""
	}
	e.dropWarmLocked()
	e.mu.Unlock()

	// The deadline covers headers and format probing. Once attached, the
	// source remains open for progressive playback until Close or replacement.
	timeout := time.AfterFunc(45*time.Second, cancel)
	defer timeout.Stop()
	player, source, err := e.openPlayer(ctx, cache, url, isRemote, src)

	e.mu.Lock()
	defer e.mu.Unlock()
	if gen != e.loadGen || ctx.Err() != nil {
		if source != nil {
			_ = source.Close()
		}
		if player != nil {
			player.Close()
		}
		cancel()
		if gen == e.loadGen {
			e.loadCancel = nil
		}
		return context.Canceled
	}
	if err != nil {
		cancel()
		e.loadCancel = nil
		return err
	}
	e.src = source
	e.attachPlayerLocked(player)
	e.watchCacheLocked(url, source)
	return nil
}

func (e *MyGoEngine) openPlayer(
	ctx context.Context, cache *playCache, url string, remote bool, src *progressiveSource,
) (*audio.Player, *progressiveSource, error) {
	if !remote {
		file, err := os.Open(url)
		if err != nil {
			return nil, nil, err
		}
		player, err := audio.OpenStream(file)
		if err != nil {
			_ = file.Close()
		}
		return player, nil, err
	}
	if cache != nil && src == nil {
		if file, ok := cache.Lookup(url); ok {
			player, err := audio.OpenStream(file)
			if err == nil {
				return player, nil, nil
			}
			_ = file.Close()
		}
	}
	if src == nil {
		var err error
		src, err = openProgressiveContext(ctx, e.client, url)
		if err != nil {
			return nil, nil, err
		}
	}
	stop := context.AfterFunc(ctx, func() { _ = src.Close() })
	player, err := audio.OpenStream(src)
	stop()
	if err != nil {
		_ = src.Close()
		return nil, nil, err
	}
	return player, src, nil
}

func (e *MyGoEngine) cancelLoadLocked() {
	e.loadGen++
	if e.loadCancel != nil {
		e.loadCancel()
		e.loadCancel = nil
	}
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
	if !strings.HasPrefix(url, "http://") && !strings.HasPrefix(url, "https://") {
		return
	}
	if !e.allowPrivate && netpolicy.Validate(url) != nil {
		return
	}
	e.mu.Lock()
	if e.warmURL == url {
		e.mu.Unlock()
		return
	}
	e.dropWarmLocked()
	e.warmURL = url
	if e.cache != nil {
		if file, ok := e.cache.Lookup(url); ok {
			_ = file.Close()
			e.mu.Unlock()
			return
		}
	}
	ctx, cancel := context.WithCancel(context.Background())
	e.warmCancel = cancel
	gen := e.warmGen
	e.mu.Unlock()

	go func() {
		timeout := time.AfterFunc(45*time.Second, cancel)
		defer timeout.Stop()
		src, err := openProgressiveContext(ctx, e.client, url)
		e.mu.Lock()
		defer e.mu.Unlock()
		if gen != e.warmGen || err != nil {
			if src != nil {
				_ = src.Close()
			}
			cancel()
			if gen == e.warmGen {
				e.dropWarmLocked()
			}
			return
		}
		e.warmSrc = src
	}()
}

func (e *MyGoEngine) DropWarm() {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.dropWarmLocked()
}

func (e *MyGoEngine) dropWarmLocked() {
	e.warmGen++
	if e.warmCancel != nil {
		e.warmCancel()
		e.warmCancel = nil
	}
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
	e.cancelLoadLocked()
	return e.closeCurrentLocked()
}

func (e *MyGoEngine) closeCurrentLocked() error {
	if e.src != nil {
		_ = e.src.Close()
		e.src = nil
	}
	if e.player != nil {
		e.player.Close()
		e.player = nil
	}
	return nil
}

var _ Engine = (*MyGoEngine)(nil)
