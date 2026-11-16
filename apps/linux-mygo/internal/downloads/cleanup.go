package downloads

import (
	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// Cleanup removes downloaded audio files while protecting active playback/jobs.
type Cleanup struct {
	coord            *Coordinator
	currentPlayback  func() *core.EpisodePlaybackIdentity
	listFeedEpisodes func(feedKey core.FeedKey) ([]core.EpisodeSnapshot, error)
}

// NewCleanup builds a cleanup service.
func NewCleanup(
	coord *Coordinator,
	currentPlayback func() *core.EpisodePlaybackIdentity,
	listFeedEpisodes func(feedKey core.FeedKey) ([]core.EpisodeSnapshot, error),
) *Cleanup {
	return &Cleanup{
		coord:            coord,
		currentPlayback:  currentPlayback,
		listFeedEpisodes: listFeedEpisodes,
	}
}

// Estimate previews removable files for a scope.
func (c *Cleanup) Estimate(scope core.CleanupScope) (core.CleanupEstimate, error) {
	targets, err := c.candidates(scope)
	if err != nil {
		return core.CleanupEstimate{}, err
	}
	var protected, candidates int
	var bytes int64
	for _, a := range targets {
		if c.isProtected(a) {
			protected++
			continue
		}
		candidates++
		if a.ByteSize != nil {
			bytes += *a.ByteSize
		} else if a.RelativePath != nil {
			if sz := c.coord.Files().ByteSize(*a.RelativePath); sz != nil {
				bytes += *sz
			}
		}
	}
	return core.CleanupEstimate{
		CandidateCount: candidates,
		EstimatedBytes: bytes,
		ProtectedCount: protected,
	}, nil
}

// Perform deletes unprotected assets in scope.
func (c *Cleanup) Perform(scope core.CleanupScope) (core.CleanupReport, error) {
	targets, err := c.candidates(scope)
	if err != nil {
		return core.CleanupReport{}, err
	}
	report := core.CleanupReport{}
	for _, a := range targets {
		if c.isProtected(a) {
			report.SkippedProtected++
			continue
		}
		var freed int64
		if a.RelativePath != nil {
			if sz := c.coord.Files().ByteSize(*a.RelativePath); sz != nil {
				freed = *sz
			} else if a.ByteSize != nil {
				freed = *a.ByteSize
			}
			if err := c.coord.Files().RemoveRelativePath(*a.RelativePath); err != nil {
				report.Failures = append(report.Failures, err.Error())
				continue
			}
		}
		c.coord.Files().RemoveTemporary(a.FeedKey, a.EpisodeKey)
		if err := c.coord.Store().DeleteAsset(a.FeedKey, a.EpisodeKey); err != nil {
			report.Failures = append(report.Failures, err.Error())
			continue
		}
		_ = c.coord.Store().DeleteJob(a.FeedKey, a.EpisodeKey)
		report.RemovedFiles++
		report.FreedBytes += freed
	}
	_ = c.coord.ReloadSnapshots()
	return report, nil
}

func (c *Cleanup) isProtected(a core.DownloadAssetSnapshot) bool {
	if c.currentPlayback != nil {
		if cur := c.currentPlayback(); cur != nil {
			if cur.FeedKey.Raw == a.FeedKey.Raw && cur.EpisodeKey.Raw == a.EpisodeKey.Raw {
				return true
			}
		}
	}
	return c.coord.IsActiveJob(a.FeedKey, a.EpisodeKey)
}

func (c *Cleanup) candidates(scope core.CleanupScope) ([]core.DownloadAssetSnapshot, error) {
	switch scope.Kind {
	case core.CleanupEpisode:
		asset, err := c.coord.Store().FetchAsset(scope.FeedKey, scope.EpisodeKey)
		if err != nil {
			return nil, err
		}
		if asset == nil || !asset.IsValid {
			return nil, nil
		}
		return []core.DownloadAssetSnapshot{*asset}, nil
	case core.CleanupPodcast:
		return c.coord.Store().ListCompletedAssetsByFeed(scope.FeedKey)
	case core.CleanupKeepNewest:
		assets, err := c.coord.Store().ListCompletedAssetsByFeed(scope.FeedKey)
		if err != nil {
			return nil, err
		}
		keep := scope.KeepCount
		if keep < 0 {
			keep = 0
		}
		if keep >= len(assets) {
			return nil, nil
		}
		return assets[keep:], nil
	case core.CleanupGlobalPlayedDownloads:
		return c.coord.Store().ListPlayedValidAssets()
	default:
		return nil, nil
	}
}
