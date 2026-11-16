package core

import (
	"crypto/sha256"
	"encoding/hex"
	"net/url"
	"strings"
	"time"
)

// EpisodeIdentitySource is the native-v1 identity material kind.
type EpisodeIdentitySource string

const (
	IdentityGUID      EpisodeIdentitySource = "guid"
	IdentityLink      EpisodeIdentitySource = "link"
	IdentityEnclosure EpisodeIdentitySource = "enclosure"
	IdentityTitleDate EpisodeIdentitySource = "title-date"
)

// EpisodeKey is episode identity scoped to a feed.
type EpisodeKey struct {
	Raw    string
	Source EpisodeIdentitySource
}

func (k EpisodeKey) String() string { return k.Raw }

// ResolveEpisodeKey picks the first usable native-v1 identity source.
func ResolveEpisodeKey(guid, link, enclosureURL, title *string, pubDate *time.Time) *EpisodeKey {
	if g := trimmedNonEmptyPtr(guid); g != nil {
		return episodeKeyFromMaterial(IdentityGUID, "guid\t"+*g)
	}
	if l := absoluteHTTPURLString(link); l != nil {
		return episodeKeyFromMaterial(IdentityLink, "link\t"+*l)
	}
	if e := absoluteHTTPURLString(enclosureURL); e != nil {
		return episodeKeyFromMaterial(IdentityEnclosure, "enclosure\t"+*e)
	}
	if t := trimmedNonEmptyPtr(title); t != nil && pubDate != nil {
		material := "title-date\t" + *t + "\t" + HashMaterialDate(*pubDate)
		return episodeKeyFromMaterial(IdentityTitleDate, material)
	}
	return nil
}

// HashMaterialDate formats UTC as YYYY-MM-DDTHH:MM:SSZ without fractional seconds.
func HashMaterialDate(t time.Time) string {
	u := t.UTC()
	return u.Format("2006-01-02T15:04:05Z")
}

func episodeKeyFromMaterial(source EpisodeIdentitySource, material string) *EpisodeKey {
	sum := sha256.Sum256([]byte(material))
	return &EpisodeKey{Raw: hex.EncodeToString(sum[:]), Source: source}
}

func trimmedNonEmptyPtr(value *string) *string {
	if value == nil {
		return nil
	}
	trimmed := strings.TrimSpace(*value)
	if trimmed == "" {
		return nil
	}
	return &trimmed
}

func absoluteHTTPURLString(value *string) *string {
	trimmed := trimmedNonEmptyPtr(value)
	if trimmed == nil {
		return nil
	}
	u, err := url.Parse(*trimmed)
	if err != nil || u.Host == "" {
		return nil
	}
	scheme := strings.ToLower(u.Scheme)
	if scheme != "http" && scheme != "https" {
		return nil
	}
	s := u.String()
	return &s
}
