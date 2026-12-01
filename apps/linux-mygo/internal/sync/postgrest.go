package sync

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"time"
)

// TokenProvider supplies the current access token and user id for PostgREST.
type TokenProvider func() (accessToken, userID string, ok bool)

// PostgRESTRemote talks to Supabase tables like Flutter RemoteSyncDataSource.
type PostgRESTRemote struct {
	cfg    Config
	token  TokenProvider
	client *http.Client
}

// NewPostgRESTRemote builds a live remote client.
func NewPostgRESTRemote(cfg Config, token TokenProvider) *PostgRESTRemote {
	return &PostgRESTRemote{
		cfg:    cfg,
		token:  token,
		client: &http.Client{Timeout: 60 * time.Second},
	}
}

func (r *PostgRESTRemote) EnsureProfile(userID, email string) error {
	row := map[string]any{"id": userID, "email": email}
	_, err := r.upsert("profiles", "id", []map[string]any{row})
	return err
}

func (r *PostgRESTRemote) FetchPodcastsUpdatedAfter(since *time.Time) ([]map[string]any, error) {
	return r.fetchPaged("podcasts", "", since, "updated_at")
}

func (r *PostgRESTRemote) FetchEpisodesUpdatedAfter(since *time.Time) ([]map[string]any, error) {
	return r.fetchPaged("episodes", "", since, "updated_at")
}

func (r *PostgRESTRemote) FetchSubscriptions() ([]map[string]any, error) {
	userID, err := r.requireUserID()
	if err != nil {
		return nil, err
	}
	return r.fetchPaged("user_podcast_subscriptions", "user_id=eq."+url.QueryEscape(userID), nil, "")
}

func (r *PostgRESTRemote) FetchPlaybackHistoryUpdatedAfter(since *time.Time) ([]map[string]any, error) {
	userID, err := r.requireUserID()
	if err != nil {
		return nil, err
	}
	return r.fetchPaged("playback_history", "user_id=eq."+url.QueryEscape(userID), since, "last_update_time")
}

func (r *PostgRESTRemote) FetchFavoritesUpdatedAfter(since *time.Time) ([]map[string]any, error) {
	userID, err := r.requireUserID()
	if err != nil {
		return nil, err
	}
	// Favorites table has no reliable updated_at in Flutter fetch; full list.
	_ = since
	return r.fetchPaged("favorites", "user_id=eq."+url.QueryEscape(userID), nil, "")
}

func (r *PostgRESTRemote) FetchQueueItems() ([]map[string]any, error) {
	userID, err := r.requireUserID()
	if err != nil {
		return nil, err
	}
	return r.fetchPaged("queue_items", "user_id=eq."+url.QueryEscape(userID), nil, "")
}

func (r *PostgRESTRemote) UpsertPodcasts(rows []map[string]any) ([]map[string]any, error) {
	return r.upsert("podcasts", "itunes_id", rows)
}

func (r *PostgRESTRemote) UpsertEpisodes(rows []map[string]any) ([]map[string]any, error) {
	return r.upsert("episodes", "guid,podcast_id", rows)
}

func (r *PostgRESTRemote) UpsertSubscriptions(rows []map[string]any) error {
	userID, err := r.requireUserID()
	if err != nil {
		return err
	}
	for i := range rows {
		rows[i]["user_id"] = userID
	}
	_, err = r.upsert("user_podcast_subscriptions", "user_id,podcast_id", rows)
	return err
}

func (r *PostgRESTRemote) UpsertPlaybackHistory(rows []map[string]any) ([]map[string]any, error) {
	userID, err := r.requireUserID()
	if err != nil {
		return nil, err
	}
	for i := range rows {
		rows[i]["user_id"] = userID
	}
	return r.upsert("playback_history", "user_id,episode_id", rows)
}

func (r *PostgRESTRemote) UpsertFavorites(rows []map[string]any) ([]map[string]any, error) {
	userID, err := r.requireUserID()
	if err != nil {
		return nil, err
	}
	for i := range rows {
		rows[i]["user_id"] = userID
	}
	return r.upsert("favorites", "user_id,episode_id", rows)
}

func (r *PostgRESTRemote) UpsertQueueItems(rows []map[string]any) ([]map[string]any, error) {
	userID, err := r.requireUserID()
	if err != nil {
		return nil, err
	}
	for i := range rows {
		rows[i]["user_id"] = userID
	}
	return r.upsert("queue_items", "user_id,episode_id", rows)
}

func (r *PostgRESTRemote) DeleteSubscription(podcastCloudID string) error {
	userID, err := r.requireUserID()
	if err != nil {
		return err
	}
	q := fmt.Sprintf("user_id=eq.%s&podcast_id=eq.%s", url.QueryEscape(userID), url.QueryEscape(podcastCloudID))
	return r.do("DELETE", "user_podcast_subscriptions?"+q, nil, nil)
}

func (r *PostgRESTRemote) DeleteFavorite(episodeCloudID string) error {
	userID, err := r.requireUserID()
	if err != nil {
		return err
	}
	q := fmt.Sprintf("user_id=eq.%s&episode_id=eq.%s", url.QueryEscape(userID), url.QueryEscape(episodeCloudID))
	return r.do("DELETE", "favorites?"+q, nil, nil)
}

func (r *PostgRESTRemote) DeleteQueueItem(episodeCloudID string) error {
	userID, err := r.requireUserID()
	if err != nil {
		return err
	}
	q := fmt.Sprintf("user_id=eq.%s&episode_id=eq.%s", url.QueryEscape(userID), url.QueryEscape(episodeCloudID))
	return r.do("DELETE", "queue_items?"+q, nil, nil)
}

func (r *PostgRESTRemote) requireUserID() (string, error) {
	if r.token == nil {
		return "", fmt.Errorf("no token provider")
	}
	_, userID, ok := r.token()
	if !ok || userID == "" {
		return "", fmt.Errorf("user not authenticated")
	}
	return userID, nil
}

func (r *PostgRESTRemote) fetchPaged(table, filter string, since *time.Time, sinceCol string) ([]map[string]any, error) {
	var all []map[string]any
	offset := 0
	for {
		q := url.Values{}
		q.Set("select", "*")
		q.Set("order", "id.asc")
		q.Set("offset", strconv.Itoa(offset))
		q.Set("limit", strconv.Itoa(PageSize))
		path := table + "?" + q.Encode()
		if filter != "" {
			path += "&" + filter
		}
		if since != nil && sinceCol != "" {
			path += "&" + sinceCol + "=gt." + url.QueryEscape(since.UTC().Format(time.RFC3339Nano))
		}
		var page []map[string]any
		if err := r.do("GET", path, nil, &page); err != nil {
			return nil, err
		}
		all = append(all, page...)
		if len(page) < PageSize {
			return all, nil
		}
		offset += len(page)
	}
}

func (r *PostgRESTRemote) upsert(table, onConflict string, rows []map[string]any) ([]map[string]any, error) {
	if len(rows) == 0 {
		return nil, nil
	}
	var out []map[string]any
	groups := make(map[string][]map[string]any)
	var groupOrder []string
	for _, row := range rows {
		keys := make([]string, 0, len(row))
		for key := range row {
			keys = append(keys, key)
		}
		sort.Strings(keys)
		key := strings.Join(keys, ",")
		if groups[key] == nil {
			groupOrder = append(groupOrder, key)
		}
		groups[key] = append(groups[key], row)
	}
	for _, key := range groupOrder {
		group := groups[key]
		for start := 0; start < len(group); start += UpsertChunkSize {
			end := start + UpsertChunkSize
			if end > len(group) {
				end = len(group)
			}
			chunk := group[start:end]
			path := table + "?on_conflict=" + url.QueryEscape(onConflict)
			var page []map[string]any
			if err := r.do("POST", path, chunk, &page); err != nil {
				return nil, err
			}
			out = append(out, page...)
		}
	}
	return out, nil
}

func (r *PostgRESTRemote) do(method, path string, body any, dest any) error {
	if !r.cfg.IsConfigured() {
		return fmt.Errorf("supabase not configured")
	}
	access, _, ok := r.token()
	if !ok || access == "" {
		return fmt.Errorf("user not authenticated")
	}
	var reader io.Reader
	if body != nil {
		data, err := json.Marshal(body)
		if err != nil {
			return err
		}
		reader = bytes.NewReader(data)
	}
	base := strings.TrimRight(r.cfg.URL, "/")
	req, err := http.NewRequest(method, base+"/rest/v1/"+path, reader)
	if err != nil {
		return err
	}
	req.Header.Set("apikey", r.cfg.AnonKey)
	req.Header.Set("Authorization", "Bearer "+access)
	req.Header.Set("Accept", "application/json")
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Prefer", "resolution=merge-duplicates,return=representation")
	}
	resp, err := r.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("postgrest %s %s: HTTP %d: %s", method, path, resp.StatusCode, string(data))
	}
	if dest == nil || len(data) == 0 || string(data) == "null" {
		return nil
	}
	return json.Unmarshal(data, dest)
}

var _ Remote = (*PostgRESTRemote)(nil)
