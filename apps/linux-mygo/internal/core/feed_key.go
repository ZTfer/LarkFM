package core

import (
	"crypto/sha256"
	"encoding/hex"
)

// FeedKey is the stable feed identity: lowercase hex SHA-256 of the
// native-v1 canonical URL (UTF-8).
type FeedKey struct {
	Raw string
}

func (k FeedKey) String() string { return k.Raw }

func (k FeedKey) IsZero() bool { return k.Raw == "" }

// FeedKeyFromCanonical hashes an already-canonical absolute URL string.
func FeedKeyFromCanonical(canonical string) FeedKey {
	sum := sha256.Sum256([]byte(canonical))
	return FeedKey{Raw: hex.EncodeToString(sum[:])}
}

// FeedKeyFromRawURL normalizes then hashes a user-entered URL.
func FeedKeyFromRawURL(raw string) (FeedKey, string, error) {
	canonical, err := CanonicalFeedURL(raw)
	if err != nil {
		return FeedKey{}, "", err
	}
	return FeedKeyFromCanonical(canonical), canonical, nil
}
