package playback

import (
	"context"
	"errors"
	"fmt"
	"io"
	"math"
	"net/http"
	"os"
	"sync"
	"sync/atomic"
	"time"
)

const (
	// maxMemPrealloc caps in-memory reservation for a known Content-Length.
	maxMemPrealloc = 32 << 20
	// memPreferMax keeps bodies at or below this size in RAM when length is known.
	memPreferMax = 8 << 20
	// headBytes is enough magic for MyGo format sniffing before OpenStream.
	headBytes = 16
	// starvedAfter marks a wait as buffering for the UI.
	starvedAfter = 250 * time.Millisecond
)

// progressiveSource is an HTTP body that grows while readers wait for bytes.
// It implements io.ReadSeeker and io.Closer for audio.OpenStream.
type progressiveSource struct {
	mu           sync.Mutex
	cond         *sync.Cond
	data         []byte
	file         *os.File
	part         string
	n            int64
	size         int64
	pos          int64
	done         bool
	err          error
	cancel       context.CancelFunc
	closed       bool
	waitingSince atomic.Int64 // unix nano while blocked in waitFor/Read, else 0
	url          string
}

// openProgressive starts a GET and returns as soon as the response headers
// and the first head bytes are available (or the download fails).
func openProgressive(client *http.Client, url string) (*progressiveSource, error) {
	return openProgressiveContext(context.Background(), client, url)
}

func openProgressiveContext(parent context.Context, client *http.Client, url string) (*progressiveSource, error) {
	if client == nil {
		client = http.DefaultClient
	}
	ctx, cancel := context.WithCancel(parent)
	s := &progressiveSource{cancel: cancel, url: url}
	s.cond = sync.NewCond(&s.mu)

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		cancel()
		return nil, err
	}
	resp, err := client.Do(req)
	if err != nil {
		cancel()
		return nil, err
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		_ = resp.Body.Close()
		cancel()
		return nil, fmt.Errorf("http %d", resp.StatusCode)
	}
	s.size = resp.ContentLength
	if s.size < 0 {
		s.size = 0
	}
	if err := s.prepareBuffer(); err != nil {
		_ = resp.Body.Close()
		cancel()
		return nil, err
	}

	go s.fetch(resp)

	if s.waitFor(headBytes) < headBytes && s.failErr() != nil {
		_ = s.Close()
		return nil, s.failErr()
	}
	if s.available() == 0 {
		err := s.failErr()
		_ = s.Close()
		if err == nil {
			err = io.ErrUnexpectedEOF
		}
		return nil, err
	}
	return s, nil
}

func (s *progressiveSource) prepareBuffer() error {
	useFile := s.size == 0 || s.size > memPreferMax
	if !useFile {
		capHint := s.size
		if capHint > maxMemPrealloc {
			capHint = maxMemPrealloc
		}
		s.data = make([]byte, 0, capHint)
		return nil
	}
	f, err := os.CreateTemp("", "larkfm-stream-*")
	if err != nil {
		return err
	}
	s.file, s.part = f, f.Name()
	return nil
}

func (s *progressiveSource) fetch(resp *http.Response) {
	defer resp.Body.Close()
	buf := make([]byte, 64<<10)
	for {
		n, err := resp.Body.Read(buf)
		if n > 0 {
			s.append(buf[:n])
		}
		if err == io.EOF {
			s.finish(nil)
			return
		}
		if err != nil {
			s.finish(err)
			return
		}
	}
}

func (s *progressiveSource) append(b []byte) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.done || s.closed {
		return
	}
	if s.file != nil {
		if _, err := s.file.Write(b); err != nil {
			s.done, s.err = true, err
			s.cond.Broadcast()
			return
		}
	} else {
		s.data = append(s.data, b...)
	}
	s.n += int64(len(b))
	s.cond.Broadcast()
}

func (s *progressiveSource) finish(err error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.done {
		return
	}
	s.done = true
	if err != nil && !errors.Is(err, context.Canceled) {
		s.err = err
	} else if err != nil {
		s.err = err
	}
	s.cond.Broadcast()
}

func (s *progressiveSource) waitFor(need int64) int64 {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.beginWait()
	for s.n < need && !s.done {
		s.cond.Wait()
	}
	s.endWait()
	return s.n
}

func (s *progressiveSource) beginWait() {
	s.waitingSince.Store(time.Now().UnixNano())
}

func (s *progressiveSource) endWait() {
	s.waitingSince.Store(0)
}

// Starved reports whether a Read/wait has blocked longer than starvedAfter.
func (s *progressiveSource) Starved() bool {
	since := s.waitingSince.Load()
	return since != 0 && time.Now().UnixNano()-since >= int64(starvedAfter)
}

func (s *progressiveSource) available() int64 {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.n
}

func (s *progressiveSource) failErr() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.err
}

// Progress returns downloaded fraction when Content-Length is known.
func (s *progressiveSource) Progress() float64 {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.done && s.err == nil {
		return 1
	}
	if s.size <= 0 {
		return 0
	}
	return float64(s.n) / float64(s.size)
}

func (s *progressiveSource) Read(p []byte) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.beginWait()
	for s.n <= s.pos && !s.done {
		s.cond.Wait()
	}
	s.endWait()
	if s.n <= s.pos {
		if s.err != nil {
			return 0, s.err
		}
		return 0, io.EOF
	}
	n, err := s.readAtLocked(p, s.pos)
	s.pos += int64(n)
	if n == 0 && err == nil {
		if s.err != nil {
			return 0, s.err
		}
		return 0, io.EOF
	}
	return n, err
}

func (s *progressiveSource) Seek(offset int64, whence int) (int64, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var abs int64
	switch whence {
	case io.SeekStart:
		abs = offset
	case io.SeekCurrent:
		abs = s.pos + offset
	case io.SeekEnd:
		// Do not wait for the whole body: report Content-Length when known,
		// else available bytes once done, else MaxInt64 so format probes
		// that seek to end do not stall the first play.
		end := s.size
		if s.done || end <= 0 {
			end = s.n
		}
		if end <= 0 {
			end = math.MaxInt64
		}
		abs = end + offset
	default:
		return 0, fmt.Errorf("progressive: invalid whence %d", whence)
	}
	if abs < 0 {
		return 0, errors.New("progressive: seek before start")
	}
	s.pos = abs
	return abs, nil
}

func (s *progressiveSource) readAtLocked(p []byte, off int64) (int, error) {
	avail := s.n - off
	if avail <= 0 {
		return 0, nil
	}
	n := int(avail)
	if n > len(p) {
		n = len(p)
	}
	if s.file != nil {
		return s.file.ReadAt(p[:n], off)
	}
	return copy(p, s.data[off:off+int64(n)]), nil
}

// Close cancels the download and releases the buffer / temp file.
func (s *progressiveSource) Close() error {
	if s.cancel != nil {
		s.cancel()
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.closed {
		return nil
	}
	s.closed = true
	if !s.done {
		s.done = true
		s.err = context.Canceled
	}
	s.cond.Broadcast()
	var closeErr error
	if s.file != nil {
		closeErr = s.file.Close()
		s.file = nil
	}
	if s.part != "" {
		_ = os.Remove(s.part)
		s.part = ""
	}
	s.data = nil
	return closeErr
}
