package sync

import (
	"fmt"
	"log"
	"strconv"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// MergeHook applies pulled remote rows into local stores.
type MergeHook interface {
	MergePodcasts(rows []map[string]any) error
	MergeEpisodes(rows []map[string]any) error
	MergeSubscriptions(rows []map[string]any) error
	MergePlaybackHistory(rows []map[string]any) error
	MergeFavorites(rows []map[string]any) error
	MergeQueueItems(rows []map[string]any) error
}

// LibraryMerge applies pulled remote rows into local library + cloud maps.
type LibraryMerge struct {
	Store core.SyncStore
	Lib   Library
}

func (m *LibraryMerge) MergePodcasts(rows []map[string]any) error {
	if m == nil || m.Store == nil {
		return nil
	}
	var failures int
	for _, row := range rows {
		cloudID := asString(row["id"])
		if cloudID == "" {
			continue
		}
		feedURL := firstRSSURL(row)
		title := asString(row["title"])
		if title == "" {
			title = "Podcast"
		}
		var feedKey core.FeedKey
		if feedURL != "" {
			key, err := m.Lib.EnsureFeed(feedURL, title, strPtr(asString(row["author"])), strPtr(asString(row["description"])), strPtr(asString(row["itunes_artwork_url"])))
			if err != nil {
				failures++
				log.Printf("[SYNC] merge podcast feed failed: %v", err)
				continue
			}
			feedKey = key
		} else if existing, _ := m.Store.FetchPodcastMapByCloudID(cloudID); existing != nil {
			feedKey = existing.FeedKey
		} else {
			continue
		}
		if err := m.Store.UpsertPodcastMap(core.CloudPodcastMap{
			FeedKey:        feedKey,
			CloudPodcastID: cloudID,
			FeedURL:        feedURL,
		}); err != nil {
			failures++
			log.Printf("[SYNC] merge podcast map failed: %v", err)
		}
	}
	if failures > 0 {
		return fmt.Errorf("%d podcast merge failures", failures)
	}
	return nil
}

func (m *LibraryMerge) MergeEpisodes(rows []map[string]any) error {
	if m == nil || m.Store == nil || m.Lib == nil {
		return nil
	}
	var failures int
	for _, row := range rows {
		cloudID := asString(row["id"])
		podcastID := asString(row["podcast_id"])
		guid := asString(row["guid"])
		if cloudID == "" || podcastID == "" {
			continue
		}
		pm, err := m.Store.FetchPodcastMapByCloudID(podcastID)
		if err != nil || pm == nil {
			continue
		}
		title := asString(row["title"])
		audio := asString(row["audio_url"])
		link := asString(row["link"])
		var guidPtr, linkPtr, audioPtr *string
		if guid != "" {
			guidPtr = &guid
		}
		if link != "" {
			linkPtr = &link
		}
		if audio != "" {
			audioPtr = &audio
		}
		pub := parseAnyTime(row["pub_date"])
		epKey := core.ResolveEpisodeKey(guidPtr, linkPtr, audioPtr, strPtr(title), pub)
		if epKey == nil {
			continue
		}
		var dur *int
		if d := asInt(row["duration"]); d > 0 {
			ms := d * 1000
			if d > 100000 { // already ms-ish
				ms = d
			}
			dur = &ms
		}
		ep := core.CatalogEpisode{
			FeedKey:      pm.FeedKey,
			EpisodeKey:   *epKey,
			Title:        title,
			GUID:         guidPtr,
			Link:         linkPtr,
			EnclosureURL: audioPtr,
			PubDate:      pub,
			DurationMs:   dur,
			Summary:      strPtr(asString(row["description"])),
		}
		if err := m.Lib.UpsertEpisode(ep); err != nil {
			failures++
			continue
		}
		_ = m.Store.UpsertEpisodeMap(core.CloudEpisodeMap{
			FeedKey:        pm.FeedKey,
			EpisodeKey:     *epKey,
			CloudEpisodeID: cloudID,
			CloudPodcastID: podcastID,
		})
	}
	if failures > 0 {
		return fmt.Errorf("%d episode merge failures", failures)
	}
	return nil
}

func (m *LibraryMerge) MergeSubscriptions(rows []map[string]any) error {
	if m == nil || m.Lib == nil || m.Store == nil {
		return nil
	}
	for _, row := range rows {
		podcastID := asString(row["podcast_id"])
		if podcastID == "" {
			continue
		}
		pm, err := m.Store.FetchPodcastMapByCloudID(podcastID)
		if err != nil || pm == nil {
			continue
		}
		if err := m.Lib.EnsureActiveSubscription(pm.FeedKey); err != nil {
			log.Printf("[SYNC] merge subscription failed: %v", err)
		}
	}
	return nil
}

func (m *LibraryMerge) MergePlaybackHistory(rows []map[string]any) error {
	if m == nil || m.Lib == nil || m.Store == nil {
		return nil
	}
	for _, row := range rows {
		epCloud := asString(row["episode_id"])
		if epCloud == "" {
			continue
		}
		em, err := m.Store.FetchEpisodeMapByCloudID(epCloud)
		if err != nil || em == nil {
			// Fallback: resolve via guid if map missing.
			continue
		}
		pos := asInt(row["last_played_position_ms"])
		playedAt := parseAnyTime(row["last_update_time"])
		if playedAt == nil {
			now := time.Now().UTC()
			playedAt = &now
		}
		title := asString(row["title"])
		_ = m.Lib.UpsertProgress(core.EpisodeStateSnapshot{
			FeedKey:      em.FeedKey,
			EpisodeKey:   em.EpisodeKey,
			PositionMs:   pos,
			IsCompleted:  asBool(row["is_played"]),
			LastPlayedAt: *playedAt,
			Title:        title,
		})
		_ = m.Lib.UpsertHistory(core.ListeningHistorySnapshot{
			FeedKey:        em.FeedKey,
			EpisodeKey:     em.EpisodeKey,
			Title:          title,
			LastListenedAt: *playedAt,
		})
	}
	return nil
}

func (m *LibraryMerge) MergeFavorites(rows []map[string]any) error {
	if m == nil || m.Lib == nil || m.Store == nil {
		return nil
	}
	for _, row := range rows {
		epCloud := asString(row["episode_id"])
		if epCloud == "" {
			continue
		}
		em, err := m.Store.FetchEpisodeMapByCloudID(epCloud)
		if err != nil || em == nil {
			continue
		}
		_ = m.Lib.AddFavorite(core.FavoriteSnapshot{
			FeedKey:     em.FeedKey,
			EpisodeKey:  em.EpisodeKey,
			Title:       asString(row["episode_guid"]),
			FavoritedAt: time.Now().UTC(),
		})
	}
	return nil
}

func (m *LibraryMerge) MergeQueueItems(rows []map[string]any) error {
	if m == nil || m.Lib == nil || m.Store == nil {
		return nil
	}
	// Sort by position if present.
	type scored struct {
		pos  int
		item core.QueueEntrySnapshot
	}
	var scoredItems []scored
	for _, row := range rows {
		epCloud := asString(row["episode_id"])
		if epCloud == "" {
			continue
		}
		em, err := m.Store.FetchEpisodeMapByCloudID(epCloud)
		if err != nil || em == nil {
			continue
		}
		scoredItems = append(scoredItems, scored{
			pos: asInt(row["position"]),
			item: core.QueueEntrySnapshot{
				FeedKey:    em.FeedKey,
				EpisodeKey: em.EpisodeKey,
				Title:      asString(row["episode_guid"]),
				SortIndex:  asInt(row["position"]),
			},
		})
	}
	for i := 0; i < len(scoredItems); i++ {
		for j := i + 1; j < len(scoredItems); j++ {
			if scoredItems[j].pos < scoredItems[i].pos {
				scoredItems[i], scoredItems[j] = scoredItems[j], scoredItems[i]
			}
		}
	}
	items := make([]core.QueueEntrySnapshot, 0, len(scoredItems))
	for _, s := range scoredItems {
		items = append(items, s.item)
	}
	return m.Lib.ReplaceQueue(items)
}

func firstRSSURL(row map[string]any) string {
	if s := asString(row["feed_url"]); s != "" {
		return s
	}
	switch v := row["rss_urls"].(type) {
	case []any:
		if len(v) > 0 {
			return asString(v[0])
		}
	case []string:
		if len(v) > 0 {
			return v[0]
		}
	}
	return ""
}

func asString(v any) string {
	switch t := v.(type) {
	case string:
		return t
	case float64:
		return strconv.FormatInt(int64(t), 10)
	case int:
		return strconv.Itoa(t)
	case int64:
		return strconv.FormatInt(t, 10)
	default:
		if v == nil {
			return ""
		}
		return fmt.Sprint(v)
	}
}

func asInt(v any) int {
	switch t := v.(type) {
	case float64:
		return int(t)
	case int:
		return t
	case int64:
		return int(t)
	case string:
		n, _ := strconv.Atoi(t)
		return n
	default:
		return 0
	}
}

func asBool(v any) bool {
	switch t := v.(type) {
	case bool:
		return t
	case float64:
		return t != 0
	case string:
		return t == "true" || t == "1"
	default:
		return false
	}
}

func strPtr(s string) *string {
	if s == "" {
		return nil
	}
	return &s
}

func parseAnyTime(v any) *time.Time {
	s := asString(v)
	if s == "" {
		return nil
	}
	if t, err := time.Parse(time.RFC3339Nano, s); err == nil {
		return &t
	}
	if t, err := time.Parse(time.RFC3339, s); err == nil {
		return &t
	}
	return nil
}
