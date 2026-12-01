package sync

import (
	"fmt"
	"log"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// MergeHook applies pulled remote rows into local stores.
type MergeHook interface {
	MergePodcasts(rows []map[string]any) error
	MergeEpisodes(rows []map[string]any) error
	MergeSubscriptions(rows []map[string]any, userID string) error
	MergePlaybackHistory(rows []map[string]any) error
	MergeFavorites(rows []map[string]any, userID string) error
	MergeQueueItems(rows []map[string]any, userID string) error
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
			stamp := parseAnyTime(row["last_updated"])
			if stamp == nil {
				stamp = parseAnyTime(row["updated_at"])
			}
			if stamp == nil {
				zero := time.Unix(0, 0)
				stamp = &zero
			}
			key, err := m.Lib.EnsureFeed(feedURL, title, strPtr(asString(row["author"])), strPtr(asString(row["description"])), strPtr(asString(row["itunes_artwork_url"])), *stamp)
			if err != nil {
				failures++
				log.Printf("[SYNC] merge podcast feed failed: %v", err)
				continue
			}
			feedKey = key
		} else {
			existing, err := m.Store.FetchPodcastMapByCloudID(cloudID)
			if err == nil && existing == nil && asString(row["legacy_id"]) != "" {
				existing, err = m.Store.FetchPodcastMapByCloudID(asString(row["legacy_id"]))
			}
			if err != nil {
				failures++
				continue
			}
			if existing == nil {
				continue
			}
			feedKey = existing.FeedKey
		}
		if err := m.Store.UpsertPodcastMap(core.CloudPodcastMap{
			FeedKey:        feedKey,
			CloudPodcastID: cloudID,
			ItunesID:       asString(row["itunes_id"]),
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
		if guid != "" && guid != link && guid != audio {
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
		existing, err := m.Store.FetchEpisodeMapByCloudID(cloudID)
		if err == nil && existing == nil && asString(row["legacy_id"]) != "" {
			existing, err = m.Store.FetchEpisodeMapByCloudID(asString(row["legacy_id"]))
		}
		if err != nil {
			failures++
			continue
		}
		if existing != nil && existing.FeedKey == pm.FeedKey {
			epKey = &existing.EpisodeKey
		}
		if strings.HasPrefix(guid, "legacy-redacted:") && asString(row["legacy_id"]) != "" {
			if existing == nil || existing.FeedKey != pm.FeedKey {
				continue
			}
			// Preserve the real local episode and migrate only its cloud ID.
			if err := m.Store.UpsertEpisodeMap(core.CloudEpisodeMap{
				FeedKey: pm.FeedKey, EpisodeKey: *epKey, CloudEpisodeID: cloudID, CloudPodcastID: podcastID,
			}); err != nil {
				failures++
			}
			continue
		}
		if epKey == nil {
			continue
		}
		var dur *int
		if d := asInt(row["duration"]); d > 0 {
			ms := d * 1000
			dur = &ms
		}
		ep := core.CatalogEpisode{
			FeedKey:          pm.FeedKey,
			EpisodeKey:       *epKey,
			Title:            title,
			GUID:             guidPtr,
			Link:             linkPtr,
			EnclosureURL:     audioPtr,
			PubDate:          pub,
			DurationMs:       dur,
			Summary:          strPtr(asString(row["description"])),
			ContentUpdatedAt: parseAnyTime(row["updated_at"]),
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

func (m *LibraryMerge) MergeSubscriptions(rows []map[string]any, userID string) error {
	if m == nil || m.Lib == nil || m.Store == nil {
		return nil
	}
	pending, err := pendingSet(m.Store, core.TombstoneSubscription, userID)
	if err != nil {
		return err
	}
	pulled := map[string]struct{}{}
	for _, row := range rows {
		podcastID := asString(row["podcast_id"])
		if podcastID == "" {
			continue
		}
		pulled[podcastID] = struct{}{}
		if _, skip := pending[podcastID]; skip {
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
	// Unsubscribe locals previously pushed but absent from the full pull.
	if raw, ok, err := m.Store.GetMeta(userID, core.SyncMetaPushedSubs); err == nil && ok && raw != "" {
		for _, id := range splitCSV(raw) {
			if id == "" {
				continue
			}
			if _, still := pulled[id]; still {
				continue
			}
			if _, skip := pending[id]; skip {
				continue
			}
			pm, err := m.Store.FetchPodcastMapByCloudID(id)
			if err != nil || pm == nil {
				continue
			}
			if err := m.Lib.CancelSubscription(pm.FeedKey); err != nil {
				log.Printf("[SYNC] merge unsubscribe failed: %v", err)
			}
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
		if err != nil {
			return err
		}
		if em == nil {
			continue
		}
		playedAt := parseAnyTime(row["last_update_time"])
		if playedAt == nil {
			continue
		}
		deleted := asBool(row["is_deleted"])
		title := asString(row["title"])
		if err := m.Lib.UpsertHistory(core.ListeningHistorySnapshot{
			FeedKey: em.FeedKey, EpisodeKey: em.EpisodeKey, Title: title,
			LastListenedAt: *playedAt, IsDeleted: deleted,
		}); err != nil {
			return err
		}
		if deleted || row["last_played_position_ms"] == nil {
			continue
		}
		local, err := m.Lib.FetchEpisodeState(em.FeedKey, em.EpisodeKey)
		if err != nil {
			return err
		}
		if local != nil && !playedAt.After(local.LastPlayedAt) {
			continue
		}
		if err := m.Lib.UpsertProgress(core.EpisodeStateSnapshot{
			FeedKey: em.FeedKey, EpisodeKey: em.EpisodeKey, Title: title,
			PositionMs:   asInt(row["last_played_position_ms"]),
			IsCompleted:  asBool(row["is_played"]) || asString(row["status"]) == "completed",
			LastPlayedAt: *playedAt,
		}); err != nil {
			return err
		}
	}
	return nil
}

func (m *LibraryMerge) MergeFavorites(rows []map[string]any, userID string) error {
	if m == nil || m.Lib == nil || m.Store == nil {
		return nil
	}
	pending, err := pendingSet(m.Store, core.TombstoneFavorite, userID)
	if err != nil {
		return err
	}
	known, err := m.knownEpisodeIDs(userID, core.SyncMetaPushedFavs)
	if err != nil {
		return err
	}
	cloudEpisodeIDs := map[string]struct{}{}
	for _, row := range rows {
		epCloud := asString(row["episode_id"])
		if epCloud == "" {
			continue
		}
		cloudEpisodeIDs[epCloud] = struct{}{}
		if _, skip := pending[epCloud]; skip {
			continue
		}
		em, err := m.Store.FetchEpisodeMapByCloudID(epCloud)
		if err != nil || em == nil {
			continue
		}
		title := asString(row["episode_guid"])
		if title == "" {
			title = epCloud
		}
		if err := m.Lib.AddFavorite(core.FavoriteSnapshot{
			FeedKey:     em.FeedKey,
			EpisodeKey:  em.EpisodeKey,
			Title:       title,
			FavoritedAt: time.Now().UTC(),
		}); err != nil {
			return err
		}
	}
	// A catalog episode map does not establish remote favorite membership.
	// Only remove absent items that this account previously pulled or pushed.
	favs, err := m.Lib.ListFavorites()
	if err != nil {
		return err
	}
	for _, f := range favs {
		em, err := m.Store.FetchEpisodeMapByComposite(f.CompositeKey())
		if err != nil || em == nil || em.CloudEpisodeID == "" {
			continue
		}
		if _, synced := known[em.CloudEpisodeID]; !synced {
			continue
		}
		if _, keep := cloudEpisodeIDs[em.CloudEpisodeID]; keep {
			continue
		}
		if _, skip := pending[em.CloudEpisodeID]; skip {
			continue
		}
		if err := m.Lib.RemoveFavorite(f.FeedKey, f.EpisodeKey); err != nil {
			return err
		}
	}
	return m.savePulledEpisodeIDs(userID, core.SyncMetaPushedFavs, cloudEpisodeIDs)
}

func (m *LibraryMerge) MergeQueueItems(rows []map[string]any, userID string) error {
	if m == nil || m.Lib == nil || m.Store == nil {
		return nil
	}
	pending, err := pendingSet(m.Store, core.TombstoneQueue, userID)
	if err != nil {
		return err
	}
	known, err := m.knownEpisodeIDs(userID, core.SyncMetaPushedQueue)
	if err != nil {
		return err
	}
	cloudEpisodeIDs := map[string]struct{}{}
	var pulled []core.QueueEntrySnapshot
	addedByEpisode := make(map[string]*time.Time)
	for _, row := range rows {
		episodeID := asString(row["episode_id"])
		if episodeID == "" {
			continue
		}
		cloudEpisodeIDs[episodeID] = struct{}{}
		if _, skip := pending[episodeID]; skip {
			continue
		}
		mapping, err := m.Store.FetchEpisodeMapByCloudID(episodeID)
		if err != nil {
			return err
		}
		if mapping == nil {
			continue
		}
		addedByEpisode[episodeID] = parseAnyTime(row["added_at"])
		pulled = append(pulled, core.QueueEntrySnapshot{
			FeedKey: mapping.FeedKey, EpisodeKey: mapping.EpisodeKey,
			Title: asString(row["episode_guid"]), SortIndex: asInt(row["position"]),
			AddedAt: parseAnyTime(row["added_at"]),
		})
	}
	sort.SliceStable(pulled, func(i, j int) bool { return pulled[i].SortIndex < pulled[j].SortIndex })

	local, err := m.Lib.ListQueue()
	if err != nil {
		return err
	}
	items := make([]core.QueueEntrySnapshot, 0, len(local)+len(pulled))
	seen := make(map[string]struct{}, len(local)+len(pulled))
	for _, item := range local {
		mapping, err := m.Store.FetchEpisodeMapByComposite(item.CompositeKey())
		if err != nil {
			return err
		}
		if mapping != nil {
			if item.AddedAt == nil {
				item.AddedAt = addedByEpisode[mapping.CloudEpisodeID]
			}
			_, synced := known[mapping.CloudEpisodeID]
			_, stillInCloud := cloudEpisodeIDs[mapping.CloudEpisodeID]
			if synced && !stillInCloud {
				continue
			}
		}
		items = append(items, item)
		seen[item.CompositeKey()] = struct{}{}
	}
	for _, item := range pulled {
		if _, exists := seen[item.CompositeKey()]; exists {
			continue
		}
		items = append(items, item)
		seen[item.CompositeKey()] = struct{}{}
	}
	if err := m.Lib.ReplaceQueue(items); err != nil {
		return err
	}
	return m.savePulledEpisodeIDs(userID, core.SyncMetaPushedQueue, cloudEpisodeIDs)
}

func (m *LibraryMerge) knownEpisodeIDs(userID, key string) (map[string]struct{}, error) {
	raw, _, err := m.Store.GetMeta(userID, key)
	if err != nil {
		return nil, err
	}
	known := map[string]struct{}{}
	for _, id := range splitCSV(raw) {
		known[id] = struct{}{}
	}
	return known, nil
}

func (m *LibraryMerge) savePulledEpisodeIDs(userID, key string, pulled map[string]struct{}) error {
	ids := make([]string, 0, len(pulled))
	for id := range pulled {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	return m.Store.SetMeta(userID, key, joinCSV(ids))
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

func pendingSet(store core.SyncStore, kind, userID string) (map[string]struct{}, error) {
	ids, err := store.PendingTombstones(kind, userID)
	if err != nil {
		return nil, err
	}
	out := make(map[string]struct{}, len(ids))
	for _, id := range ids {
		out[id] = struct{}{}
	}
	return out, nil
}

func splitCSV(raw string) []string {
	if raw == "" {
		return nil
	}
	parts := make([]string, 0)
	start := 0
	for i := 0; i <= len(raw); i++ {
		if i == len(raw) || raw[i] == ',' {
			part := raw[start:i]
			if part != "" {
				parts = append(parts, part)
			}
			start = i + 1
		}
	}
	return parts
}
