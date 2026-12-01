package sync

import "github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"

// pushDeletes applies pending tombstones for a kind then resolves them.
func (e *Engine) pushDeletes(kind string, userID string, del func(id string) error) error {
	pending, err := e.store.PendingTombstones(kind, userID)
	if err != nil {
		return err
	}
	for _, id := range pending {
		if err := del(id); err != nil {
			return err
		}
	}
	return e.store.ResolveTombstones(kind, userID, pending)
}

// RecordTombstoneIfMapped records a cloud delete when a local map exists.
func (e *Engine) RecordTombstoneIfMapped(kind string, feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
	if e.store == nil || e.auth == nil {
		return nil
	}
	var userID string
	if session := e.auth.Session(); session != nil {
		userID = session.UserID
	} else if e.lib != nil {
		var err error
		userID, err = e.lib.LastUserID()
		if err != nil {
			return err
		}
	}
	if userID == "" {
		return nil
	}
	switch kind {
	case core.TombstoneFavorite, core.TombstoneQueue:
		m, err := e.store.FetchEpisodeMapByComposite(feedKey.Raw + "|" + episodeKey.Raw)
		if err != nil || m == nil || m.CloudEpisodeID == "" {
			return err
		}
		return e.store.RecordTombstone(kind, m.CloudEpisodeID, userID)
	case core.TombstoneSubscription:
		m, err := e.store.FetchPodcastMapByFeed(feedKey)
		if err != nil || m == nil || m.CloudPodcastID == "" {
			return err
		}
		return e.store.RecordTombstone(kind, m.CloudPodcastID, userID)
	default:
		return nil
	}
}

// Relink prior membership and outstanding deletes before updating catalog maps.
func (e *Engine) remapLegacyMembership(snapshot pullSnapshot, userID string) error {
	for _, catalog := range []struct {
		kind string
		meta string
		rows []map[string]any
	}{
		{core.TombstoneSubscription, core.SyncMetaPushedSubs, snapshot.Podcasts},
		{core.TombstoneFavorite, core.SyncMetaPushedFavs, snapshot.Episodes},
		{core.TombstoneQueue, core.SyncMetaPushedQueue, snapshot.Episodes},
	} {
		aliases := map[string]string{}
		for _, row := range catalog.rows {
			oldID, id := asString(row["legacy_id"]), asString(row["id"])
			if oldID != "" && id != "" && oldID != id {
				aliases[oldID] = id
			}
		}
		if len(aliases) == 0 {
			continue
		}
		raw, found, err := e.store.GetMeta(userID, catalog.meta)
		if err != nil {
			return err
		}
		if found {
			ids := splitCSV(raw)
			changed := false
			for i, oldID := range ids {
				if id, ok := aliases[oldID]; ok {
					ids[i], changed = id, true
				}
			}
			if changed {
				if err := e.store.SetMeta(userID, catalog.meta, joinCSV(ids)); err != nil {
					return err
				}
			}
		}

		pending, err := e.store.PendingTombstones(catalog.kind, userID)
		if err != nil {
			return err
		}
		for _, oldID := range pending {
			if id, ok := aliases[oldID]; ok {
				if err := e.store.RecordTombstone(catalog.kind, id, userID); err != nil {
					return err
				}
				if err := e.store.ResolveTombstones(catalog.kind, userID, []string{oldID}); err != nil {
					return err
				}
			}
		}
	}
	return nil
}
