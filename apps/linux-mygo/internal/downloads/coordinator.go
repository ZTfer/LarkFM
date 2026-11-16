package downloads

import (
	"context"
	"sort"
	"sync"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// MaxConcurrent is the MVP download concurrency.
const MaxConcurrent = 2

// Coordinator owns the download queue and file reconcile.
type Coordinator struct {
	mu sync.Mutex

	store     core.DownloadRepository
	files     *FileStore
	transport *Transport
	onChange  func()

	jobs   []core.DownloadJobSnapshot
	assets []core.DownloadAssetSnapshot

	cancels        map[string]context.CancelFunc
	pauseRequested map[string]bool
	cancelled      map[string]bool
	active         int
}

// NewCoordinator builds a download coordinator.
func NewCoordinator(store core.DownloadRepository, files *FileStore, transport *Transport) *Coordinator {
	if transport == nil {
		transport = &Transport{}
	}
	return &Coordinator{
		store:          store,
		files:          files,
		transport:      transport,
		cancels:        make(map[string]context.CancelFunc),
		pauseRequested: make(map[string]bool),
		cancelled:      make(map[string]bool),
	}
}

// SetOnChange registers a UI invalidate callback.
func (c *Coordinator) SetOnChange(fn func()) {
	c.mu.Lock()
	c.onChange = fn
	c.mu.Unlock()
}

func (c *Coordinator) notify() {
	c.mu.Lock()
	fn := c.onChange
	c.mu.Unlock()
	if fn != nil {
		fn()
	}
}

// Jobs returns a snapshot of current jobs.
func (c *Coordinator) Jobs() []core.DownloadJobSnapshot {
	c.mu.Lock()
	defer c.mu.Unlock()
	out := make([]core.DownloadJobSnapshot, len(c.jobs))
	copy(out, c.jobs)
	return out
}

// Assets returns a snapshot of download assets.
func (c *Coordinator) Assets() []core.DownloadAssetSnapshot {
	c.mu.Lock()
	defer c.mu.Unlock()
	out := make([]core.DownloadAssetSnapshot, len(c.assets))
	copy(out, c.assets)
	return out
}

// ReloadSnapshots refreshes in-memory lists from the repository.
func (c *Coordinator) ReloadSnapshots() error {
	jobs, err := c.store.ListJobs()
	if err != nil {
		return err
	}
	assets, err := c.store.ListAssets()
	if err != nil {
		return err
	}
	c.mu.Lock()
	c.jobs = jobs
	c.assets = assets
	c.mu.Unlock()
	c.notify()
	return nil
}

// ReconcileOnLaunch pauses incomplete jobs and validates asset files.
func (c *Coordinator) ReconcileOnLaunch() error {
	if err := c.ReloadSnapshots(); err != nil {
		return err
	}
	c.mu.Lock()
	jobs := append([]core.DownloadJobSnapshot(nil), c.jobs...)
	assets := append([]core.DownloadAssetSnapshot(nil), c.assets...)
	c.mu.Unlock()

	for _, job := range jobs {
		if job.Status == core.DownloadDownloading || job.Status == core.DownloadPending {
			job.Status = core.DownloadPaused
			job.UpdatedAt = time.Now().UTC()
			_ = c.store.UpsertJob(job)
		}
	}

	knownPaths := map[string]struct{}{}
	for _, asset := range assets {
		if asset.RelativePath != nil {
			knownPaths[*asset.RelativePath] = struct{}{}
		}
		if asset.RelativePath == nil {
			if asset.IsValid {
				asset.IsValid = false
				asset.UpdatedAt = time.Now().UTC()
				_ = c.store.UpsertAsset(asset)
			}
			continue
		}
		if !c.files.FileExists(*asset.RelativePath) && asset.IsValid {
			asset.IsValid = false
			asset.UpdatedAt = time.Now().UTC()
			_ = c.store.UpsertAsset(asset)
		}
	}

	names, _ := c.files.ListRelativeFiles()
	jobByStem := map[string]core.DownloadJobSnapshot{}
	for _, job := range jobs {
		stem := RelativePath(job.FeedKey, job.EpisodeKey)
		jobByStem[stem] = job
	}
	for _, name := range names {
		switch {
		case len(name) > 6 && name[len(name)-6:] == ".audio":
			if _, ok := knownPaths[name]; !ok {
				_ = c.files.RemoveRelativePath(name)
			}
		case len(name) > 8 && name[len(name)-8:] == ".partial":
			stem := name[:len(name)-8]
			job, ok := jobByStem[stem]
			if !ok || (job.Status != core.DownloadPaused && job.Status != core.DownloadPending) {
				_ = c.files.RemoveRelativePath(name)
			}
		}
	}

	if err := c.ReloadSnapshots(); err != nil {
		return err
	}
	c.pumpQueue()
	return nil
}

// Enqueue adds one episode download if not already present.
func (c *Coordinator) Enqueue(feedKey core.FeedKey, episodeKey core.EpisodeKey, title, enclosureURL string) (bool, error) {
	if enclosureURL == "" {
		return false, nil
	}
	c.clearCancelled(feedKey.Raw + "|" + episodeKey.Raw)
	if asset, err := c.store.FetchAsset(feedKey, episodeKey); err == nil && asset != nil && asset.IsValid &&
		asset.RelativePath != nil && c.files.FileExists(*asset.RelativePath) {
		return false, nil
	}
	if existing, err := c.store.FetchJob(feedKey, episodeKey); err == nil && existing != nil {
		switch existing.Status {
		case core.DownloadPending, core.DownloadDownloading, core.DownloadPaused:
			return false, nil
		}
	}
	job := core.DownloadJobSnapshot{
		FeedKey:      feedKey,
		EpisodeKey:   episodeKey,
		Title:        title,
		EnclosureURL: enclosureURL,
		Status:       core.DownloadPending,
		Progress:     0,
		UpdatedAt:    time.Now().UTC(),
	}
	if err := c.store.UpsertJob(job); err != nil {
		return false, err
	}
	_ = c.ReloadSnapshots()
	c.pumpQueue()
	return true, nil
}

// EnqueueBatch enqueues many episodes and reports counts.
func (c *Coordinator) EnqueueBatch(episodes []core.EpisodeSnapshot) core.BatchDownloadResult {
	var result core.BatchDownloadResult
	for _, ep := range episodes {
		if ep.EnclosureURL == nil || *ep.EnclosureURL == "" {
			result.Failed++
			continue
		}
		ok, err := c.Enqueue(ep.FeedKey, ep.EpisodeKey, ep.Title, *ep.EnclosureURL)
		if err != nil {
			result.Failed++
			continue
		}
		if ok {
			result.Added++
		} else {
			result.AlreadyPresent++
		}
	}
	return result
}

// Pause requests pause for an active or pending job.
func (c *Coordinator) Pause(feedKey core.FeedKey, episodeKey core.EpisodeKey) {
	key := feedKey.Raw + "|" + episodeKey.Raw
	c.mu.Lock()
	c.pauseRequested[key] = true
	if cancel, ok := c.cancels[key]; ok {
		cancel()
	}
	c.mu.Unlock()
}

// Resume moves paused/failed jobs back to pending.
func (c *Coordinator) Resume(feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
	key := feedKey.Raw + "|" + episodeKey.Raw
	c.mu.Lock()
	delete(c.pauseRequested, key)
	delete(c.cancelled, key)
	c.mu.Unlock()

	job, err := c.store.FetchJob(feedKey, episodeKey)
	if err != nil || job == nil {
		return err
	}
	if job.Status == core.DownloadPaused || job.Status == core.DownloadFailed {
		job.Status = core.DownloadPending
		job.ErrorMessage = nil
		job.UpdatedAt = time.Now().UTC()
		if err := c.store.UpsertJob(*job); err != nil {
			return err
		}
		_ = c.ReloadSnapshots()
		c.pumpQueue()
	}
	return nil
}

// Cancel removes the job and temporary file.
func (c *Coordinator) Cancel(feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
	key := feedKey.Raw + "|" + episodeKey.Raw
	c.mu.Lock()
	delete(c.pauseRequested, key)
	c.cancelled[key] = true
	if cancel, ok := c.cancels[key]; ok {
		cancel()
		delete(c.cancels, key)
	}
	c.mu.Unlock()

	c.files.RemoveTemporary(feedKey, episodeKey)
	if err := c.store.DeleteJob(feedKey, episodeKey); err != nil {
		return err
	}
	_ = c.ReloadSnapshots()
	c.pumpQueue()
	return nil
}

func (c *Coordinator) wasCancelled(key string) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.cancelled[key]
}

func (c *Coordinator) clearCancelled(key string) {
	c.mu.Lock()
	delete(c.cancelled, key)
	c.mu.Unlock()
}

// Retry resumes a failed job.
func (c *Coordinator) Retry(feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
	return c.Resume(feedKey, episodeKey)
}

// LocalAbsolutePath returns a verified local file path for playback.
func (c *Coordinator) LocalAbsolutePath(feedKey core.FeedKey, episodeKey core.EpisodeKey) (string, error) {
	asset, err := c.store.FetchAsset(feedKey, episodeKey)
	if err != nil {
		return "", err
	}
	if asset == nil || !asset.IsValid || asset.RelativePath == nil {
		return "", nil
	}
	if !c.files.FileExists(*asset.RelativePath) {
		asset.IsValid = false
		asset.UpdatedAt = time.Now().UTC()
		_ = c.store.UpsertAsset(*asset)
		_ = c.ReloadSnapshots()
		return "", nil
	}
	return c.files.AbsolutePath(*asset.RelativePath), nil
}

// ApplyAutoDownload enqueues newly inserted episodes per subscription policy.
func (c *Coordinator) ApplyAutoDownload(sub core.SubscriptionSnapshot, newly []core.EpisodeSnapshot) {
	if !sub.AutoDownloadEnabled {
		return
	}
	var eligible []core.EpisodeSnapshot
	for _, ep := range newly {
		if ep.PubDate == nil {
			continue
		}
		if ep.EnclosureURL == nil || *ep.EnclosureURL == "" {
			continue
		}
		eligible = append(eligible, ep)
	}
	sort.Slice(eligible, func(i, j int) bool {
		return eligible[i].PubDate.After(*eligible[j].PubDate)
	})
	limit := int(sub.AutoDownloadLimit)
	if limit <= 0 {
		limit = 1
	}
	if len(eligible) > limit {
		eligible = eligible[:limit]
	}
	_ = c.EnqueueBatch(eligible)
}

// RemoveFeedFiles deletes managed audio files for a feed (DB rows deleted separately).
func (c *Coordinator) RemoveFeedFiles(feedKey core.FeedKey) {
	assets, err := c.store.ListCompletedAssetsByFeed(feedKey)
	if err != nil {
		assets, _ = c.store.ListAssets()
		var filtered []core.DownloadAssetSnapshot
		for _, a := range assets {
			if a.FeedKey.Raw == feedKey.Raw {
				filtered = append(filtered, a)
			}
		}
		assets = filtered
	}
	for _, a := range assets {
		if a.RelativePath != nil {
			_ = c.files.RemoveRelativePath(*a.RelativePath)
		}
		c.files.RemoveTemporary(a.FeedKey, a.EpisodeKey)
	}
	jobs, _ := c.store.ListJobs()
	for _, j := range jobs {
		if j.FeedKey.Raw == feedKey.Raw {
			key := j.CompositeKey()
			c.mu.Lock()
			if cancel, ok := c.cancels[key]; ok {
				cancel()
				delete(c.cancels, key)
			}
			c.mu.Unlock()
			c.files.RemoveTemporary(j.FeedKey, j.EpisodeKey)
		}
	}
}

func (c *Coordinator) pumpQueue() {
	c.mu.Lock()
	slots := MaxConcurrent - c.active
	jobs := append([]core.DownloadJobSnapshot(nil), c.jobs...)
	c.mu.Unlock()
	if slots <= 0 {
		return
	}
	started := 0
	for _, job := range jobs {
		if started >= slots {
			break
		}
		if job.Status != core.DownloadPending {
			continue
		}
		c.start(job)
		started++
	}
}

func (c *Coordinator) start(job core.DownloadJobSnapshot) {
	key := job.CompositeKey()
	c.mu.Lock()
	if _, busy := c.cancels[key]; busy {
		c.mu.Unlock()
		return
	}
	ctx, cancel := context.WithCancel(context.Background())
	c.cancels[key] = cancel
	c.active++
	c.mu.Unlock()

	go func() {
		defer func() {
			c.mu.Lock()
			delete(c.cancels, key)
			c.active--
			c.mu.Unlock()
			c.pumpQueue()
		}()
		c.run(ctx, job)
	}()
}

func (c *Coordinator) run(ctx context.Context, job core.DownloadJobSnapshot) {
	key := job.CompositeKey()
	defer c.clearCancelled(key)

	if c.wasCancelled(key) {
		return
	}
	job.Status = core.DownloadDownloading
	job.UpdatedAt = time.Now().UTC()
	_ = c.store.UpsertJob(job)
	_ = c.ReloadSnapshots()

	dest := c.files.TemporaryPath(job.FeedKey, job.EpisodeKey)
	err := c.transport.Download(ctx, job.EnclosureURL, dest, func(p float64) {
		if c.wasCancelled(key) {
			return
		}
		cur := job
		cur.Status = core.DownloadDownloading
		cur.Progress = p
		cur.UpdatedAt = time.Now().UTC()
		_ = c.store.UpsertJob(cur)
		_ = c.ReloadSnapshots()
	})

	if c.wasCancelled(key) {
		c.files.RemoveTemporary(job.FeedKey, job.EpisodeKey)
		_ = c.store.DeleteJob(job.FeedKey, job.EpisodeKey)
		_ = c.ReloadSnapshots()
		return
	}

	c.mu.Lock()
	paused := c.pauseRequested[key]
	if paused {
		delete(c.pauseRequested, key)
	}
	c.mu.Unlock()

	if err != nil {
		if paused || ctx.Err() != nil {
			job.Status = core.DownloadPaused
			job.UpdatedAt = time.Now().UTC()
			_ = c.store.UpsertJob(job)
			_ = c.ReloadSnapshots()
			return
		}
		msg := err.Error()
		job.Status = core.DownloadFailed
		job.ErrorMessage = &msg
		job.UpdatedAt = time.Now().UTC()
		_ = c.store.UpsertJob(job)
		_ = c.ReloadSnapshots()
		return
	}

	if paused {
		job.Status = core.DownloadPaused
		job.UpdatedAt = time.Now().UTC()
		_ = c.store.UpsertJob(job)
		_ = c.ReloadSnapshots()
		return
	}

	rel, size, err := c.files.CommitTemporary(job.FeedKey, job.EpisodeKey)
	if err != nil {
		msg := err.Error()
		job.Status = core.DownloadFailed
		job.ErrorMessage = &msg
		job.UpdatedAt = time.Now().UTC()
		_ = c.store.UpsertJob(job)
		_ = c.ReloadSnapshots()
		return
	}
	if c.wasCancelled(key) {
		_ = c.files.RemoveRelativePath(rel)
		_ = c.store.DeleteJob(job.FeedKey, job.EpisodeKey)
		_ = c.ReloadSnapshots()
		return
	}
	asset := core.DownloadAssetSnapshot{
		FeedKey:      job.FeedKey,
		EpisodeKey:   job.EpisodeKey,
		Title:        job.Title,
		EnclosureURL: job.EnclosureURL,
		RelativePath: &rel,
		ByteSize:     &size,
		IsValid:      true,
		UpdatedAt:    time.Now().UTC(),
	}
	if err := c.store.UpsertAsset(asset); err != nil {
		msg := err.Error()
		job.Status = core.DownloadFailed
		job.ErrorMessage = &msg
		job.UpdatedAt = time.Now().UTC()
		_ = c.store.UpsertJob(job)
		_ = c.ReloadSnapshots()
		return
	}
	_ = c.store.DeleteJob(job.FeedKey, job.EpisodeKey)
	_ = c.ReloadSnapshots()
}

// Files exposes the file store for cleanup.
func (c *Coordinator) Files() *FileStore {
	return c.files
}

// Store exposes the repository for cleanup.
func (c *Coordinator) Store() core.DownloadRepository {
	return c.store
}

// IsActiveJob reports whether a job is downloading or pending.
func (c *Coordinator) IsActiveJob(feedKey core.FeedKey, episodeKey core.EpisodeKey) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	key := feedKey.Raw + "|" + episodeKey.Raw
	if _, ok := c.cancels[key]; ok {
		return true
	}
	for _, j := range c.jobs {
		if j.CompositeKey() == key && (j.Status == core.DownloadDownloading || j.Status == core.DownloadPending) {
			return true
		}
	}
	return false
}
