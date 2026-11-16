package playback

import (
	"crypto/sha256"
	"encoding/hex"
	"io"
	"os"
	"path/filepath"
	"slices"
	"sync"
	"time"
)

const (
	defaultCacheMaxBytes = 1 << 30 // 1 GiB
	defaultCacheMaxFiles = 50
)

// playCache keeps completed HTTP bodies on disk for instant replay.
type playCache struct {
	mu       sync.Mutex
	dir      string
	maxBytes int64
	maxFiles int
}

func newPlayCache(dir string) *playCache {
	return &playCache{dir: dir, maxBytes: defaultCacheMaxBytes, maxFiles: defaultCacheMaxFiles}
}

func cacheKey(url string) string {
	sum := sha256.Sum256([]byte(url))
	return hex.EncodeToString(sum[:16])
}

func (c *playCache) pathFor(url string) string {
	if c == nil || c.dir == "" {
		return ""
	}
	return filepath.Join(c.dir, cacheKey(url)+".bin")
}

// Lookup opens a complete cached file for url, or nil.
func (c *playCache) Lookup(url string) (*os.File, bool) {
	if c == nil || c.dir == "" {
		return nil, false
	}
	path := c.pathFor(url)
	f, err := os.Open(path)
	if err != nil {
		return nil, false
	}
	now := time.Now()
	_ = os.Chtimes(path, now, now)
	return f, true
}

// Store copies reader to the cache entry for url, then prunes.
func (c *playCache) Store(url string, r io.Reader) error {
	if c == nil || c.dir == "" {
		return nil
	}
	if err := os.MkdirAll(c.dir, 0o700); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(c.dir, "part-*")
	if err != nil {
		return err
	}
	tmpPath := tmp.Name()
	if _, err := io.Copy(tmp, r); err != nil {
		_ = tmp.Close()
		_ = os.Remove(tmpPath)
		return err
	}
	if err := tmp.Close(); err != nil {
		_ = os.Remove(tmpPath)
		return err
	}
	final := c.pathFor(url)
	if err := os.Rename(tmpPath, final); err != nil {
		_ = os.Remove(tmpPath)
		return err
	}
	c.prune(final)
	return nil
}

// StoreFile moves or copies an existing complete file into the cache.
func (c *playCache) StoreFile(url, srcPath string) error {
	if c == nil || c.dir == "" || srcPath == "" {
		return nil
	}
	f, err := os.Open(srcPath)
	if err != nil {
		return err
	}
	defer f.Close()
	return c.Store(url, f)
}

type cachedFile struct {
	path string
	size int64
	used time.Time
}

func (c *playCache) prune(keep string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	entries, err := os.ReadDir(c.dir)
	if err != nil {
		return
	}
	var files []cachedFile
	var total int64
	for _, e := range entries {
		if e.IsDir() || filepath.Ext(e.Name()) != ".bin" {
			continue
		}
		info, err := e.Info()
		if err != nil {
			continue
		}
		path := filepath.Join(c.dir, e.Name())
		files = append(files, cachedFile{path: path, size: info.Size(), used: info.ModTime()})
		total += info.Size()
	}
	slices.SortFunc(files, func(a, b cachedFile) int { return a.used.Compare(b.used) })
	for len(files) > c.maxFiles || total > c.maxBytes {
		if len(files) == 0 {
			return
		}
		f := files[0]
		files = files[1:]
		if f.path == keep {
			files = append(files, f)
			if len(files) == 1 {
				return
			}
			continue
		}
		_ = os.Remove(f.path)
		total -= f.size
	}
}
