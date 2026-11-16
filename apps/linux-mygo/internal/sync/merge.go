package sync

import (
	"log"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// MergeHook applies pulled remote rows into local stores.
// L6 records identity maps; full catalog/progress merge deepens with live PostgREST.
type MergeHook interface {
	MergePodcasts(rows []map[string]any) error
	MergeEpisodes(rows []map[string]any) error
	MergeSubscriptions(rows []map[string]any) error
	MergePlaybackHistory(rows []map[string]any) error
	MergeFavorites(rows []map[string]any) error
	MergeQueueItems(rows []map[string]any) error
}

// MapOnlyMerge upserts cloud_id maps when feed URL / keys are present in rows.
type MapOnlyMerge struct {
	Store core.SyncStore
}

func (m *MapOnlyMerge) MergePodcasts(rows []map[string]any) error {
	if m == nil || m.Store == nil {
		return nil
	}
	for _, row := range rows {
		cloudID, _ := row["id"].(string)
		feedURL, _ := row["feed_url"].(string)
		if cloudID == "" || feedURL == "" {
			continue
		}
		feedKey, canonical, err := core.FeedKeyFromRawURL(feedURL)
		if err != nil {
			continue
		}
		if err := m.Store.UpsertPodcastMap(core.CloudPodcastMap{
			FeedKey:        feedKey,
			CloudPodcastID: cloudID,
			FeedURL:        canonical,
		}); err != nil {
			log.Printf("[SYNC] merge podcast map failed: %v", err)
			return err
		}
	}
	return nil
}

func (m *MapOnlyMerge) MergeEpisodes(rows []map[string]any) error {
	if m == nil || m.Store == nil {
		return nil
	}
	for _, row := range rows {
		cloudID, _ := row["id"].(string)
		podcastID, _ := row["podcast_id"].(string)
		guid, _ := row["guid"].(string)
		if cloudID == "" || podcastID == "" || guid == "" {
			continue
		}
		pm, err := m.Store.FetchPodcastMapByCloudID(podcastID)
		if err != nil || pm == nil {
			continue
		}
		g := guid
		epKey := core.ResolveEpisodeKey(&g, nil, nil, nil, nil)
		if epKey == nil {
			continue
		}
		if err := m.Store.UpsertEpisodeMap(core.CloudEpisodeMap{
			FeedKey:        pm.FeedKey,
			EpisodeKey:     *epKey,
			CloudEpisodeID: cloudID,
			CloudPodcastID: podcastID,
		}); err != nil {
			return err
		}
	}
	return nil
}

func (m *MapOnlyMerge) MergeSubscriptions([]map[string]any) error  { return nil }
func (m *MapOnlyMerge) MergePlaybackHistory([]map[string]any) error { return nil }
func (m *MapOnlyMerge) MergeFavorites([]map[string]any) error       { return nil }
func (m *MapOnlyMerge) MergeQueueItems([]map[string]any) error      { return nil }
