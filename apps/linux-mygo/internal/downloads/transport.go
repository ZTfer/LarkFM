package downloads

import (
	"context"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"strconv"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/netpolicy"
)

// Transport downloads enclosure bytes to a destination file.
type Transport struct {
	Client *http.Client
	// AllowPrivate lets tests fetch httptest servers on loopback.
	AllowPrivate bool
}

func (t *Transport) client() *http.Client {
	if t != nil && t.Client != nil {
		return t.Client
	}
	return &http.Client{
		// No overall timeout: enclosure bodies can be long. Connect and
		// header deadlines still fail a stalled server.
		Transport: &http.Transport{
			Proxy:                 http.ProxyFromEnvironment,
			DialContext:           (&net.Dialer{Timeout: 15 * time.Second}).DialContext,
			ResponseHeaderTimeout: 30 * time.Second,
		},
		CheckRedirect: func(req *http.Request, via []*http.Request) error {
			if len(via) >= 10 {
				return fmt.Errorf("too many redirects")
			}
			return netpolicy.ValidateURL(req.URL)
		},
	}
}

// ProgressFunc receives 0..1 progress when Content-Length (or total) is known.
type ProgressFunc func(progress float64)

// Download writes from url into destPath. If destPath already has bytes and the
// server accepts Range, it resumes; otherwise it restarts from scratch.
func (t *Transport) Download(ctx context.Context, url, destPath string, onProgress ProgressFunc) error {
	if t == nil || !t.AllowPrivate {
		if err := netpolicy.Validate(url); err != nil {
			return err
		}
	}
	var existing int64
	if info, err := os.Stat(destPath); err == nil {
		existing = info.Size()
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return err
	}
	if existing > 0 {
		req.Header.Set("Range", fmt.Sprintf("bytes=%d-", existing))
	}

	resp, err := t.client().Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()

	var offset int64
	var total int64 = -1
	switch resp.StatusCode {
	case http.StatusOK:
		offset = 0
		if cl := resp.Header.Get("Content-Length"); cl != "" {
			if n, err := strconv.ParseInt(cl, 10, 64); err == nil {
				total = n
			}
		}
		if existing > 0 {
			// Server ignored Range; restart.
			if err := os.Truncate(destPath, 0); err != nil && !os.IsNotExist(err) {
				return err
			}
		}
	case http.StatusPartialContent:
		offset = existing
		if cr := resp.Header.Get("Content-Range"); cr != "" {
			// bytes start-end/total
			var start, end, full int64
			if _, err := fmt.Sscanf(cr, "bytes %d-%d/%d", &start, &end, &full); err == nil {
				total = full
				offset = start
			}
		}
		if cl := resp.Header.Get("Content-Length"); total < 0 && cl != "" {
			if n, err := strconv.ParseInt(cl, 10, 64); err == nil {
				total = existing + n
			}
		}
	default:
		return fmt.Errorf("download HTTP %d", resp.StatusCode)
	}

	flag := os.O_CREATE | os.O_WRONLY
	if offset == 0 {
		flag |= os.O_TRUNC
	} else {
		flag |= os.O_APPEND
	}
	f, err := os.OpenFile(destPath, flag, 0o644)
	if err != nil {
		return err
	}
	defer f.Close()
	if offset > 0 {
		if _, err := f.Seek(offset, io.SeekStart); err != nil {
			return err
		}
	}

	buf := make([]byte, 64*1024)
	written := offset
	lastReport := time.Time{}
	for {
		n, readErr := resp.Body.Read(buf)
		if n > 0 {
			if _, err := f.Write(buf[:n]); err != nil {
				return err
			}
			written += int64(n)
			if onProgress != nil && total > 0 {
				now := time.Now()
				if now.Sub(lastReport) >= 200*time.Millisecond || written >= total {
					onProgress(float64(written) / float64(total))
					lastReport = now
				}
			}
		}
		if readErr == io.EOF {
			break
		}
		if readErr != nil {
			return readErr
		}
		if err := ctx.Err(); err != nil {
			return err
		}
	}
	if onProgress != nil && total > 0 {
		onProgress(1)
	}
	return nil
}
