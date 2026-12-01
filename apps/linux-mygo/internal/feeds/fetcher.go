package feeds

import (
	"context"
	"fmt"
	"io"
	"net"
	"net/http"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/netpolicy"
)

const (
	defaultTimeout   = 30 * time.Second
	defaultMaxBytes  = 8 << 20 // 8 MiB
	defaultUserAgent = "LarkFM/0.1 (+https://mellowbit.studio)"
)

// Fetcher downloads feed documents over HTTP(S).
type Fetcher struct {
	Client    *http.Client
	MaxBytes  int64
	UserAgent string
	// AllowPrivate lets tests fetch httptest servers on loopback.
	AllowPrivate bool
}

// NewFetcher returns a fetcher with finite timeout and size bounds.
func NewFetcher() *Fetcher {
	return &Fetcher{
		Client: &http.Client{
			Timeout: defaultTimeout,
			Transport: &http.Transport{
				Proxy:                 http.ProxyFromEnvironment,
				DialContext:           (&net.Dialer{Timeout: 10 * time.Second}).DialContext,
				ResponseHeaderTimeout: 20 * time.Second,
			},
			CheckRedirect: func(req *http.Request, via []*http.Request) error {
				if len(via) >= 10 {
					return fmt.Errorf("too many redirects")
				}
				if err := netpolicy.ValidateURL(req.URL); err != nil {
					return err
				}
				return nil
			},
		},
		MaxBytes:  defaultMaxBytes,
		UserAgent: defaultUserAgent,
	}
}

// FetchResult is the raw document and final URL after redirects.
type FetchResult struct {
	URL  string
	Body []byte
}

// Fetch gets url with context cancellation support.
func (f *Fetcher) Fetch(ctx context.Context, rawURL string) (FetchResult, error) {
	if f.Client == nil {
		f.Client = NewFetcher().Client
	}
	max := f.MaxBytes
	if max <= 0 {
		max = defaultMaxBytes
	}
	ua := f.UserAgent
	if ua == "" {
		ua = defaultUserAgent
	}

	if !f.AllowPrivate {
		if err := netpolicy.Validate(rawURL); err != nil {
			return FetchResult{}, err
		}
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	if err != nil {
		return FetchResult{}, err
	}
	req.Header.Set("User-Agent", ua)
	req.Header.Set("Accept", "application/rss+xml, application/xml, text/xml, */*")

	res, err := f.Client.Do(req)
	if err != nil {
		return FetchResult{}, err
	}
	defer res.Body.Close()
	if res.StatusCode < 200 || res.StatusCode >= 300 {
		return FetchResult{}, fmt.Errorf("http %d", res.StatusCode)
	}

	limited := io.LimitReader(res.Body, max+1)
	body, err := io.ReadAll(limited)
	if err != nil {
		return FetchResult{}, err
	}
	if int64(len(body)) > max {
		return FetchResult{}, fmt.Errorf("response exceeds %d bytes", max)
	}
	final := rawURL
	if res.Request != nil && res.Request.URL != nil {
		final = res.Request.URL.String()
	}
	return FetchResult{URL: final, Body: body}, nil
}
