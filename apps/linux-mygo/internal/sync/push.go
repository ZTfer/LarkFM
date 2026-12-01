package sync

import (
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

func (e *Engine) pushPodcasts(cursor ...*time.Time) error {
	if e.lib == nil {
		_, err := e.remote.UpsertPodcasts(nil)
		return err
	}
	subs, err := e.lib.ListSubscriptions(false)
	if err != nil {
		return err
	}
	var rows []map[string]any
	feedsByItunesID := make(map[string]core.SubscriptionSnapshot)
	for _, sub := range subs {
		if sub.Feed == nil || sub.Feed.CanonicalURL == "" {
			continue
		}
		itunesID := SyntheticItunesID(sub.FeedKey)
		mapping, err := e.store.FetchPodcastMapByFeed(sub.FeedKey)
		if err != nil {
			return err
		}
		if mapping != nil {
			if len(cursor) > 0 && cursor[0] != nil && !sub.Feed.UpdatedAt.After(*cursor[0]) {
				continue
			}
			if mapping.ItunesID == "" {
				// An older mapping can still be used by child rows. Wait for its
				// catalog conflict key to be pulled before upserting the podcast.
				continue
			}
			itunesID = mapping.ItunesID
		}
		rows = append(rows, podcastRow(sub, itunesID))
		feedsByItunesID[itunesID] = sub
	}
	results, err := e.remote.UpsertPodcasts(rows)
	if err != nil {
		return err
	}
	for _, row := range results {
		cloudID := asString(row["id"])
		itunesID := asString(row["itunes_id"])
		sub, ok := feedsByItunesID[itunesID]
		if cloudID == "" || !ok {
			continue
		}
		if err := e.store.UpsertPodcastMap(core.CloudPodcastMap{
			FeedKey: sub.FeedKey, CloudPodcastID: cloudID,
			FeedURL: sub.Feed.CanonicalURL, ItunesID: itunesID,
		}); err != nil {
			return err
		}
	}
	return nil
}

func podcastRow(sub core.SubscriptionSnapshot, itunesID string) map[string]any {
	title := "Podcast"
	author := ""
	desc := ""
	artwork := ""
	rss := ""
	updated := time.Now().UTC()
	if sub.Feed != nil {
		title = sub.Feed.Title
		rss = sub.Feed.CanonicalURL
		updated = sub.Feed.UpdatedAt
		if sub.Feed.Author != nil {
			author = *sub.Feed.Author
		}
		if sub.Feed.Summary != nil {
			desc = *sub.Feed.Summary
		}
		if sub.Feed.ArtworkURL != nil {
			artwork = *sub.Feed.ArtworkURL
		}
	}
	row := map[string]any{
		"title":        title,
		"author":       author,
		"description":  desc,
		"is_explicit":  false,
		"itunes_id":    itunesID,
		"last_updated": updated.UTC().Format(time.RFC3339Nano),
		"updated_at":   updated.UTC().Format(time.RFC3339Nano),
	}
	if rss != "" {
		row["rss_urls"] = []string{rss}
	}
	if artwork != "" {
		row["itunes_artwork_url"] = artwork
	}
	return row
}

func (e *Engine) pushEpisodes(cursor ...*time.Time) error {
	if e.lib == nil {
		_, err := e.remote.UpsertEpisodes(nil)
		return err
	}
	subs, err := e.lib.ListSubscriptions(true)
	if err != nil {
		return err
	}
	var rows []map[string]any
	type episodeIdentity struct {
		podcastID string
		guid      string
	}
	locals := make(map[episodeIdentity]core.EpisodeSnapshot)
	for _, sub := range subs {
		pm, err := e.store.FetchPodcastMapByFeed(sub.FeedKey)
		if err != nil {
			return err
		}
		if pm == nil || pm.CloudPodcastID == "" {
			continue
		}
		podcastID := pm.CloudPodcastID
		for offset := 0; ; offset += 200 {
			eps, err := e.lib.ListEpisodes(sub.FeedKey, 200, offset)
			if err != nil {
				return err
			}
			for _, ep := range eps {
				guid := ep.CloudGUID()
				if guid == "" {
					continue
				}
				key := ep.FeedKey.Raw + "|" + ep.EpisodeKey.Raw
				if e.episodeGUIDs != nil {
					e.episodeGUIDs[key] = guid
				}
				stamp := time.Unix(0, 0)
				if ep.ContentUpdatedAt != nil {
					stamp = *ep.ContentUpdatedAt
				} else if ep.PubDate != nil {
					stamp = *ep.PubDate
				}
				if len(cursor) > 0 && cursor[0] != nil && !stamp.After(*cursor[0]) {
					existing, err := e.store.FetchEpisodeMapByComposite(key)
					if err != nil {
						return err
					}
					if existing != nil {
						continue
					}
				}
				row := map[string]any{
					"title":      ep.Title,
					"guid":       guid,
					"podcast_id": podcastID,
					"updated_at": stamp.UTC().Format(time.RFC3339Nano),
				}
				if ep.EnclosureURL != nil {
					row["audio_url"] = *ep.EnclosureURL
				}
				if ep.Link != nil {
					row["link"] = *ep.Link
				}
				if ep.Summary != nil {
					row["description"] = *ep.Summary
				}
				if ep.PubDate != nil {
					row["pub_date"] = ep.PubDate.UTC().Format(time.RFC3339Nano)
				}
				if ep.DurationMs != nil {
					row["duration"] = *ep.DurationMs / 1000
				}
				rows = append(rows, row)
				locals[episodeIdentity{podcastID: podcastID, guid: guid}] = ep
			}
			if len(eps) < 200 {
				break
			}
		}
	}
	results, err := e.remote.UpsertEpisodes(rows)
	if err != nil {
		return err
	}
	for _, r := range results {
		cloudID := asString(r["id"])
		guid := asString(r["guid"])
		podcastID := asString(r["podcast_id"])
		local, ok := locals[episodeIdentity{podcastID: podcastID, guid: guid}]
		if cloudID == "" || !ok {
			continue
		}
		if err := e.store.UpsertEpisodeMap(core.CloudEpisodeMap{
			FeedKey: local.FeedKey, EpisodeKey: local.EpisodeKey,
			CloudEpisodeID: cloudID, CloudPodcastID: podcastID,
		}); err != nil {
			return err
		}
	}
	return nil
}

func (e *Engine) pushSubscriptions(userID string) error {
	if err := e.pushDeletes(core.TombstoneSubscription, userID, e.remote.DeleteSubscription); err != nil {
		return err
	}
	if e.lib == nil {
		_ = e.store.SetMeta(userID, core.SyncMetaPushedSubs, "")
		return e.remote.UpsertSubscriptions(nil)
	}
	subs, err := e.lib.ListSubscriptions(false)
	if err != nil {
		return err
	}
	var rows []map[string]any
	var pushedIDs []string
	for _, sub := range subs {
		pm, err := e.store.FetchPodcastMapByFeed(sub.FeedKey)
		if err != nil {
			return err
		}
		if pm == nil || pm.CloudPodcastID == "" {
			continue
		}
		podcastID := pm.CloudPodcastID
		rows = append(rows, map[string]any{
			"podcast_id": podcastID,
		})
		pushedIDs = append(pushedIDs, pm.CloudPodcastID)
	}
	if err := e.remote.UpsertSubscriptions(rows); err != nil {
		return err
	}
	return e.store.SetMeta(userID, core.SyncMetaPushedSubs, joinCSV(pushedIDs))
}

func joinCSV(ids []string) string {
	if len(ids) == 0 {
		return ""
	}
	out := ids[0]
	for i := 1; i < len(ids); i++ {
		out += "," + ids[i]
	}
	return out
}

func (e *Engine) pushPlaybackHistory() error {
	if e.lib == nil {
		_, err := e.remote.UpsertPlaybackHistory(nil)
		return err
	}
	states, err := e.lib.ListEpisodeStates()
	if err != nil {
		return err
	}
	history, err := e.lib.ListSyncHistory()
	if err != nil {
		return err
	}
	deleted := make(map[string]core.ListeningHistorySnapshot)
	for _, item := range history {
		if item.IsDeleted {
			deleted[item.CompositeKey()] = item
		}
	}

	var rows []map[string]any
	for _, st := range states {
		key := st.CompositeKey()
		if tombstone, exists := deleted[key]; exists {
			// Marking progress after clearing history preserves the deletion.
			tombstone.LastListenedAt = maxTime(tombstone.LastListenedAt, st.LastPlayedAt)
			deleted[key] = tombstone
			continue
		}
		em, err := e.store.FetchEpisodeMapByComposite(key)
		if err != nil {
			return err
		}
		if em == nil || em.CloudEpisodeID == "" {
			continue
		}
		status := "playing"
		if st.IsCompleted {
			status = "completed"
		}
		rows = append(rows, map[string]any{
			"episode_id":              em.CloudEpisodeID,
			"title":                   st.Title,
			"is_deleted":              false,
			"last_played_position_ms": st.PositionMs,
			"is_played":               st.IsCompleted,
			"last_update_time":        st.LastPlayedAt.UTC().Format(time.RFC3339Nano),
			"status":                  status,
		})
	}
	for key, item := range deleted {
		em, err := e.store.FetchEpisodeMapByComposite(key)
		if err != nil {
			return err
		}
		if em == nil || em.CloudEpisodeID == "" {
			continue
		}
		rows = append(rows, map[string]any{
			"episode_id": em.CloudEpisodeID, "is_deleted": true,
			"last_update_time": item.LastListenedAt.UTC().Format(time.RFC3339Nano),
		})
	}
	_, err = e.remote.UpsertPlaybackHistory(rows)
	return err
}

func maxTime(a, b time.Time) time.Time {
	if b.After(a) {
		return b
	}
	return a
}

func (e *Engine) pushFavorites(userID string) error {
	if err := e.pushDeletes(core.TombstoneFavorite, userID, e.remote.DeleteFavorite); err != nil {
		return err
	}
	if e.lib == nil {
		_, err := e.remote.UpsertFavorites(nil)
		return err
	}
	favs, err := e.lib.ListFavorites()
	if err != nil {
		return err
	}
	var rows []map[string]any
	var pushedIDs []string
	for _, f := range favs {
		em, err := e.store.FetchEpisodeMapByComposite(f.CompositeKey())
		if err != nil {
			return err
		}
		if em == nil || em.CloudEpisodeID == "" {
			continue
		}
		epID := em.CloudEpisodeID
		pushedIDs = append(pushedIDs, epID)
		row := map[string]any{"episode_id": epID}
		if guid := e.episodeGUIDs[f.CompositeKey()]; guid != "" {
			row["episode_guid"] = guid
		}
		rows = append(rows, row)
	}
	if _, err := e.remote.UpsertFavorites(rows); err != nil {
		return err
	}
	return e.store.SetMeta(userID, core.SyncMetaPushedFavs, joinCSV(pushedIDs))
}

func (e *Engine) pushQueueItems(userID string) error {
	if err := e.pushDeletes(core.TombstoneQueue, userID, e.remote.DeleteQueueItem); err != nil {
		return err
	}
	if e.lib == nil {
		_, err := e.remote.UpsertQueueItems(nil)
		return err
	}
	items, err := e.lib.ListQueue()
	if err != nil {
		return err
	}
	var rows []map[string]any
	var pushedIDs []string
	for i, item := range items {
		em, err := e.store.FetchEpisodeMapByComposite(item.CompositeKey())
		if err != nil {
			return err
		}
		if em == nil || em.CloudEpisodeID == "" {
			continue
		}
		epID := em.CloudEpisodeID
		pushedIDs = append(pushedIDs, epID)
		row := map[string]any{"episode_id": epID, "position": i}
		if guid := e.episodeGUIDs[item.CompositeKey()]; guid != "" {
			row["episode_guid"] = guid
		}
		if item.AddedAt != nil {
			row["added_at"] = item.AddedAt.UTC().Format(time.RFC3339Nano)
		}
		rows = append(rows, row)
	}
	if _, err := e.remote.UpsertQueueItems(rows); err != nil {
		return err
	}
	return e.store.SetMeta(userID, core.SyncMetaPushedQueue, joinCSV(pushedIDs))
}
