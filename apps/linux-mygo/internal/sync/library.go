package sync

import "github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"

// Library is an alias of core.SyncLibrary for the sync package.
type Library = core.SyncLibrary

// CatalogEpisode is an alias of core.CatalogEpisode.
type CatalogEpisode = core.CatalogEpisode

// SyntheticItunesID re-exports the core helper.
func SyntheticItunesID(feedKey core.FeedKey) string {
	return core.SyntheticItunesID(feedKey)
}
