package sync

import (
	"strconv"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

func (e *Engine) pushPodcasts() error {
	if e.lib == nil {
		_, err := e.remote.UpsertPodcasts(nil)
		return err
	}
	subs, err := e.lib.ListSubscriptions(false)
	if err != nil {
		return err
	}
	var rows []map[string]any
	var feedKeys []core.FeedKey
	for _, sub := range subs {
		if sub.Feed == nil || sub.Feed.CanonicalURL == "" {
			continue
		}
		itunesID := SyntheticItunesID(sub.FeedKey)
		if m, _ := e.store.FetchPodcastMapByFeed(sub.FeedKey); m != nil && m.CloudPodcastID != "" {
			// Prefer existing cloud id on upsert via id field when numeric.
			if id, err := strconv.Atoi(m.CloudPodcastID); err == nil {
				row := podcastRow(sub, itunesID)
				row["id"] = id
				rows = append(rows, row)
				feedKeys = append(feedKeys, sub.FeedKey)
				continue
			}
		}
		rows = append(rows, podcastRow(sub, itunesID))
		feedKeys = append(feedKeys, sub.FeedKey)
	}
	results, err := e.remote.UpsertPodcasts(rows)
	if err != nil {
		return err
	}
	for _, r := range results {
		cloudID := asString(r["id"])
		itunes := asString(r["itunes_id"])
		if cloudID == "" {
			continue
		}
		for i, fk := range feedKeys {
			if i >= len(rows) {
				break
			}
			if asString(rows[i]["itunes_id"]) == itunes || SyntheticItunesID(fk) == itunes {
				_ = e.store.UpsertPodcastMap(core.CloudPodcastMap{
					FeedKey:        fk,
					CloudPodcastID: cloudID,
					FeedURL:        asString(rows[i]["rss_urls"]),
				})
				break
			}
		}
		// rss_urls may be array — also match by synthetic id alone
		for _, fk := range feedKeys {
			if SyntheticItunesID(fk) == itunes {
				feedURL := ""
				if sub := findSub(subs, fk); sub != nil && sub.Feed != nil {
					feedURL = sub.Feed.CanonicalURL
				}
				_ = e.store.UpsertPodcastMap(core.CloudPodcastMap{
					FeedKey:        fk,
					CloudPodcastID: cloudID,
					FeedURL:        feedURL,
				})
			}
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

func findSub(subs []core.SubscriptionSnapshot, key core.FeedKey) *core.SubscriptionSnapshot {
	for i := range subs {
		if subs[i].FeedKey.Raw == key.Raw {
			return &subs[i]
		}
	}
	return nil
}

func (e *Engine) pushEpisodes() error {
	if e.lib == nil {
		_, err := e.remote.UpsertEpisodes(nil)
		return err
	}
	subs, err := e.lib.ListSubscriptions(true)
	if err != nil {
		return err
	}
	var rows []map[string]any
	var locals []core.CatalogEpisode
	for _, sub := range subs {
		pm, _ := e.store.FetchPodcastMapByFeed(sub.FeedKey)
		if pm == nil || pm.CloudPodcastID == "" {
			continue
		}
		podcastID, err := strconv.Atoi(pm.CloudPodcastID)
		if err != nil {
			continue
		}
		eps, err := e.lib.ListEpisodes(sub.FeedKey, 5000, 0)
		if err != nil {
			return err
		}
		for _, ep := range eps {
			guid := ep.CloudGUID()
			if guid == "" {
				continue
			}
			row := map[string]any{
				"title":      ep.Title,
				"guid":       guid,
				"podcast_id": podcastID,
				"updated_at": time.Now().UTC().Format(time.RFC3339Nano),
			}
			if ep.EnclosureURL != nil {
				row["audio_url"] = *ep.EnclosureURL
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
			if em, _ := e.store.FetchEpisodeMapByComposite(ep.FeedKey.Raw + "|" + ep.EpisodeKey.Raw); em != nil {
				if id, err := strconv.Atoi(em.CloudEpisodeID); err == nil {
					row["id"] = id
				}
			}
			rows = append(rows, row)
			guidCopy := guid
			locals = append(locals, core.CatalogEpisode{
				FeedKey:      ep.FeedKey,
				EpisodeKey:   ep.EpisodeKey,
				Title:        ep.Title,
				GUID:         &guidCopy,
				EnclosureURL: ep.EnclosureURL,
			})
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
		if cloudID == "" || guid == "" {
			continue
		}
		for _, local := range locals {
			localGUID := ""
			if local.GUID != nil {
				localGUID = *local.GUID
			}
			if localGUID == guid {
				_ = e.store.UpsertEpisodeMap(core.CloudEpisodeMap{
					FeedKey:        local.FeedKey,
					EpisodeKey:     local.EpisodeKey,
					CloudEpisodeID: cloudID,
					CloudPodcastID: podcastID,
				})
			}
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
		pm, _ := e.store.FetchPodcastMapByFeed(sub.FeedKey)
		if pm == nil || pm.CloudPodcastID == "" {
			continue
		}
		podcastID, err := strconv.Atoi(pm.CloudPodcastID)
		if err != nil {
			continue
		}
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
	var rows []map[string]any
	for _, st := range states {
		em, _ := e.store.FetchEpisodeMapByComposite(st.CompositeKey())
		if em == nil || em.CloudEpisodeID == "" {
			continue
		}
		epID, err := strconv.Atoi(em.CloudEpisodeID)
		if err != nil {
			continue
		}
		rows = append(rows, map[string]any{
			"episode_id":              epID,
			"title":                   st.Title,
			"last_played_position_ms": st.PositionMs,
			"is_played":               st.IsCompleted,
			"last_update_time":        st.LastPlayedAt.UTC().Format(time.RFC3339Nano),
			"status":                  "playing",
		})
	}
	_, err = e.remote.UpsertPlaybackHistory(rows)
	return err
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
	for _, f := range favs {
		em, _ := e.store.FetchEpisodeMapByComposite(f.CompositeKey())
		if em == nil || em.CloudEpisodeID == "" {
			continue
		}
		epID, err := strconv.Atoi(em.CloudEpisodeID)
		if err != nil {
			continue
		}
		rows = append(rows, map[string]any{
			"episode_id":   epID,
			"episode_guid": f.EpisodeKey.Raw,
		})
	}
	_, err = e.remote.UpsertFavorites(rows)
	return err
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
	for i, item := range items {
		em, _ := e.store.FetchEpisodeMapByComposite(item.CompositeKey())
		if em == nil || em.CloudEpisodeID == "" {
			continue
		}
		epID, err := strconv.Atoi(em.CloudEpisodeID)
		if err != nil {
			continue
		}
		rows = append(rows, map[string]any{
			"episode_id":   epID,
			"episode_guid": item.EpisodeKey.Raw,
			"position":     i,
			"added_at":     time.Now().UTC().Format(time.RFC3339Nano),
		})
	}
	_, err = e.remote.UpsertQueueItems(rows)
	return err
}
