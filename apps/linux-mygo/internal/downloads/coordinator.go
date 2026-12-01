package downloads

import (
	"context"
	"errors"
	"slices"
	"sort"
	"sync"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// MaxConcurrent is the MVP download concurrency.
const MaxConcurrent = 2

// Coordinator owns the download queue and file reconcile.
type Coordinator struct {
	mu        sync.Mutex
	changes   sync.Mutex
	snapshots sync.Mutex

	store     core.DownloadRepository
	files     *FileStore
	transport *Transport
	onChange  func()

	jobs   []core.DownloadJobSnapshot
	assets []core.DownloadAssetSnapshot

	transfers      map[string]downloadTransfer
	blockedFeeds   map[string]bool
	pauseRequested map[string]bool
	cancelled      map[string]bool
}

type downloadTransfer struct {
	cancel context.CancelFunc
	done   chan struct{}
	feed   core.FeedKey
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
		transfers:      make(map[string]downloadTransfer),
		blockedFeeds:   make(map[string]bool),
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
	err := c.loadSnapshots()
	if err == nil {
		c.notify()
	}
	return err
}

func (c *Coordinator) loadSnapshots() error {
	c.snapshots.Lock()
	defer c.snapshots.Unlock()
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
	c.changes.Lock()
	added, err := c.enqueue(feedKey, episodeKey, title, enclosureURL)
	c.changes.Unlock()
	if added {
		_ = c.ReloadSnapshots()
		c.pumpQueue()
	}
	return added, err
}

func (c *Coordinator) enqueue(feedKey core.FeedKey, episodeKey core.EpisodeKey, title, enclosureURL string) (bool, error) {
	c.mu.Lock()
	blocked := c.blockedFeeds[feedKey.Raw]
	c.mu.Unlock()
	if blocked {
		return false, nil
	}
	asset, err := c.store.FetchAsset(feedKey, episodeKey)
	if err != nil {
		return false, err
	}
	if asset != nil && asset.IsValid && asset.RelativePath != nil && c.files.FileExists(*asset.RelativePath) {
		return false, nil
	}
	existing, err := c.store.FetchJob(feedKey, episodeKey)
	if err != nil {
		return false, err
	}
	if existing != nil {
		switch existing.Status {
		case core.DownloadPending, core.DownloadDownloading, core.DownloadPaused:
			return false, nil
		}
	}
	job := core.DownloadJobSnapshot{
		FeedKey: feedKey, EpisodeKey: episodeKey, Title: title, EnclosureURL: enclosureURL,
		Status: core.DownloadPending, UpdatedAt: time.Now().UTC(),
	}
	if err := c.store.UpsertJob(job); err != nil {
		return false, err
	}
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

// Pause requests cancellation of an active transfer or persists a waiting job as paused.
func (c *Coordinator) Pause(feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
	key := feedKey.Raw + "|" + episodeKey.Raw
	c.changes.Lock()
	err := c.pause(feedKey, episodeKey, key)
	c.changes.Unlock()
	if err != nil {
		return err
	}
	return c.ReloadSnapshots()
}

func (c *Coordinator) pause(feedKey core.FeedKey, episodeKey core.EpisodeKey, key string) error {
	c.mu.Lock()
	c.pauseRequested[key] = true
	transfer, active := c.transfers[key]
	c.mu.Unlock()
	if active {
		transfer.cancel()
		return nil
	}
	job, err := c.store.FetchJob(feedKey, episodeKey)
	if err == nil && job != nil && job.Status == core.DownloadPending {
		job.Status = core.DownloadPaused
		job.UpdatedAt = time.Now().UTC()
		err = c.store.UpsertJob(*job)
	}
	if err != nil || job == nil {
		c.mu.Lock()
		delete(c.pauseRequested, key)
		c.mu.Unlock()
	}
	return err
}

// Resume moves a paused or failed job back to pending.
func (c *Coordinator) Resume(feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
	key := feedKey.Raw + "|" + episodeKey.Raw
	c.changes.Lock()
	c.mu.Lock()
	transfer, active := c.transfers[key]
	wait := active && c.pauseRequested[key]
	blocked := c.blockedFeeds[feedKey.Raw]
	c.mu.Unlock()
	if wait {
		<-transfer.done
	}
	var err error
	if !blocked {
		err = c.resume(feedKey, episodeKey, key)
	}
	c.changes.Unlock()
	if err != nil {
		return err
	}
	if err := c.ReloadSnapshots(); err != nil {
		return err
	}
	c.pumpQueue()
	return nil
}

func (c *Coordinator) resume(feedKey core.FeedKey, episodeKey core.EpisodeKey, key string) error {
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
	}
	c.mu.Lock()
	delete(c.pauseRequested, key)
	c.mu.Unlock()
	return nil
}

// Cancel waits for an active transfer before removing its job and partial file.
func (c *Coordinator) Cancel(feedKey core.FeedKey, episodeKey core.EpisodeKey) error {
	key := feedKey.Raw + "|" + episodeKey.Raw
	c.changes.Lock()
	c.mu.Lock()
	delete(c.pauseRequested, key)
	c.cancelled[key] = true
	transfer, active := c.transfers[key]
	c.mu.Unlock()
	if active {
		transfer.cancel()
		<-transfer.done
	}
	err := c.store.DeleteJob(feedKey, episodeKey)
	if err == nil {
		c.files.RemoveTemporary(feedKey, episodeKey)
		err = c.loadSnapshots()
	}
	c.mu.Lock()
	delete(c.cancelled, key)
	c.mu.Unlock()
	c.changes.Unlock()
	c.notify()
	c.pumpQueue()
	return err
}

func (c *Coordinator) wasCancelled(key string) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.cancelled[key]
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

// PauseFeed blocks new transfers and drains all active jobs for this podcast.
func (c *Coordinator) PauseFeed(feedKey core.FeedKey) {
	c.changes.Lock()
	c.mu.Lock()
	c.blockedFeeds[feedKey.Raw] = true
	var active []downloadTransfer
	for key, transfer := range c.transfers {
		if transfer.feed == feedKey {
			c.pauseRequested[key] = true
			active = append(active, transfer)
		}
	}
	c.mu.Unlock()
	c.changes.Unlock()
	for _, transfer := range active {
		transfer.cancel()
	}
	for _, transfer := range active {
		<-transfer.done
	}
}

// FinishFeedRemoval updates snapshots before opening the feed to new transfers.
func (c *Coordinator) FinishFeedRemoval(feedKey core.FeedKey, removed bool) error {
	err := c.ReloadSnapshots()
	c.mu.Lock()
	delete(c.blockedFeeds, feedKey.Raw)
	if removed {
		if err != nil {
			c.jobs = slices.DeleteFunc(c.jobs, func(job core.DownloadJobSnapshot) bool { return job.FeedKey == feedKey })
			c.assets = slices.DeleteFunc(c.assets, func(asset core.DownloadAssetSnapshot) bool { return asset.FeedKey == feedKey })
		}
		prefix := feedKey.Raw + "|"
		for key := range c.pauseRequested {
			if len(key) >= len(prefix) && key[:len(prefix)] == prefix {
				delete(c.pauseRequested, key)
			}
		}
	}
	c.mu.Unlock()
	c.pumpQueue()
	return err
}

// RemoveCommittedFiles cleans up the paths captured by the committed transaction.
func (c *Coordinator) RemoveCommittedFiles(feedKey core.FeedKey, assetPaths []string, jobs []core.EpisodeKey) error {
	var failures []error
	for _, path := range assetPaths {
		failures = append(failures, c.files.RemoveRelativePath(path))
	}
	for _, episodeKey := range jobs {
		failures = append(failures, c.files.RemoveRelativePath(TemporaryRelativePath(feedKey, episodeKey)))
	}
	return errors.Join(failures...)
}

func (c *Coordinator) pumpQueue() {
	c.mu.Lock()
	jobs := append([]core.DownloadJobSnapshot(nil), c.jobs...)
	c.mu.Unlock()
	for _, job := range jobs {
		if job.Status == core.DownloadPending {
			c.start(job)
		}
	}
}

func (c *Coordinator) start(job core.DownloadJobSnapshot) {
	key := job.CompositeKey()
	c.mu.Lock()
	defer c.mu.Unlock()
	if len(c.transfers) >= MaxConcurrent || c.blockedFeeds[job.FeedKey.Raw] ||
		c.pauseRequested[key] || c.cancelled[key] {
		return
	}
	if _, busy := c.transfers[key]; busy {
		return
	}
	// Jobs captured by a different pump may already have changed or completed.
	found := false
	for _, current := range c.jobs {
		if current.CompositeKey() == key && current.Status == core.DownloadPending {
			job, found = current, true
			break
		}
	}
	if !found {
		return
	}
	ctx, cancel := context.WithCancel(context.Background())
	transfer := downloadTransfer{cancel: cancel, done: make(chan struct{}), feed: job.FeedKey}
	c.transfers[key] = transfer
	go func() {
		defer func() {
			cancel()
			c.mu.Lock()
			delete(c.transfers, key)
			close(transfer.done)
			c.mu.Unlock()
			c.pumpQueue()
		}()
		c.run(ctx, job)
	}()
}

func (c *Coordinator) run(ctx context.Context, job core.DownloadJobSnapshot) {
	key := job.CompositeKey()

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
		return
	}

	c.mu.Lock()
	paused := c.pauseRequested[key]
	c.mu.Unlock()

	if err != nil {
		if paused || ctx.Err() != nil {
			if stored, err := c.store.FetchJob(job.FeedKey, job.EpisodeKey); err == nil && stored != nil {
				job.Progress = stored.Progress
			}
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
	if _, ok := c.transfers[key]; ok {
		return true
	}
	for _, j := range c.jobs {
		if j.CompositeKey() == key && (j.Status == core.DownloadDownloading || j.Status == core.DownloadPending) {
			return true
		}
	}
	return false
}
