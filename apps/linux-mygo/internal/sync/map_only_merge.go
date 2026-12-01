package sync

import (
	"log"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// MapOnlyMerge upserts cloud_id maps when feed URL / keys are present (contract tests).
type MapOnlyMerge struct {
	Store core.SyncStore
}

func (m *MapOnlyMerge) MergePodcasts(rows []map[string]any) error {
	if m == nil || m.Store == nil {
		return nil
	}
	for _, row := range rows {
		cloudID, _ := row["id"].(string)
		feedURL := firstRSSURL(row)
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
			ItunesID:       asString(row["itunes_id"]),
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

func (m *MapOnlyMerge) MergeSubscriptions([]map[string]any, string) error { return nil }
func (m *MapOnlyMerge) MergePlaybackHistory([]map[string]any) error       { return nil }
func (m *MapOnlyMerge) MergeFavorites([]map[string]any, string) error     { return nil }
func (m *MapOnlyMerge) MergeQueueItems([]map[string]any, string) error    { return nil }
