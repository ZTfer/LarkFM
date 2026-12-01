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
