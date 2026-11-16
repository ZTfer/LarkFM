package core

import (
	"net/url"
	"strings"
)

// CanonicalFeedURL normalizes a user-entered feed URL per native-v1.
func CanonicalFeedURL(raw string) (string, error) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return "", ErrEmptyURL()
	}

	withScheme := trimmed
	if !strings.Contains(trimmed, "://") {
		withScheme = "https://" + trimmed
	}

	u, err := url.Parse(withScheme)
	if err != nil {
		return "", ErrInvalidURL(trimmed)
	}

	scheme := strings.ToLower(u.Scheme)
	if scheme == "" {
		return "", ErrInvalidURL(trimmed)
	}
	if scheme != "http" && scheme != "https" {
		return "", ErrUnsupportedScheme(scheme)
	}

	host := strings.ToLower(u.Hostname())
	if host == "" {
		return "", ErrInvalidURL(trimmed)
	}

	u.Scheme = scheme
	u.Fragment = ""
	if port := u.Port(); port != "" &&
		!((scheme == "http" && port == "80") || (scheme == "https" && port == "443")) {
		u.Host = host + ":" + port
	} else {
		u.Host = host
	}

	return u.String(), nil
}
