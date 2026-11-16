package downloads

import (
	"crypto/sha256"
	"encoding/hex"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// RelativePath returns the stable managed audio relative path for an episode.
// Matches Apple DownloadFileNaming: sha256(feedKey|episodeKey).audio
func RelativePath(feedKey core.FeedKey, episodeKey core.EpisodeKey) string {
	material := feedKey.Raw + "|" + episodeKey.Raw
	sum := sha256.Sum256([]byte(material))
	return hex.EncodeToString(sum[:]) + ".audio"
}

// TemporaryRelativePath is the in-progress download sibling.
func TemporaryRelativePath(feedKey core.FeedKey, episodeKey core.EpisodeKey) string {
	return RelativePath(feedKey, episodeKey) + ".partial"
}
