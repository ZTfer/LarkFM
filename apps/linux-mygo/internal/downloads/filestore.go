package downloads

import (
	"fmt"
	"os"
	"path/filepath"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

// FileStore manages files under the audio root directory.
type FileStore struct {
	Root string
}

// NewFileStore ensures the root directory exists.
func NewFileStore(root string) (*FileStore, error) {
	if root == "" {
		return nil, fmt.Errorf("empty audio root")
	}
	if err := os.MkdirAll(root, 0o755); err != nil {
		return nil, err
	}
	return &FileStore{Root: root}, nil
}

func (f *FileStore) absolute(relative string) string {
	return filepath.Join(f.Root, relative)
}

// AbsolutePath resolves a relative path under the audio root.
func (f *FileStore) AbsolutePath(relative string) string {
	return f.absolute(relative)
}

// FileExists reports whether the relative path exists as a regular file.
func (f *FileStore) FileExists(relative string) bool {
	info, err := os.Stat(f.absolute(relative))
	return err == nil && info.Mode().IsRegular()
}

// ByteSize returns the size of a relative file, or nil if missing.
func (f *FileStore) ByteSize(relative string) *int64 {
	info, err := os.Stat(f.absolute(relative))
	if err != nil || !info.Mode().IsRegular() {
		return nil
	}
	n := info.Size()
	return &n
}

// TemporaryPath returns the absolute path for a partial download.
func (f *FileStore) TemporaryPath(feedKey core.FeedKey, episodeKey core.EpisodeKey) string {
	return f.absolute(TemporaryRelativePath(feedKey, episodeKey))
}

// RemoveTemporary deletes the partial file if present.
func (f *FileStore) RemoveTemporary(feedKey core.FeedKey, episodeKey core.EpisodeKey) {
	_ = os.Remove(f.TemporaryPath(feedKey, episodeKey))
}

// RemoveRelativePath deletes a managed relative file.
func (f *FileStore) RemoveRelativePath(relative string) error {
	if relative == "" {
		return nil
	}
	err := os.Remove(f.absolute(relative))
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	return nil
}

// CommitTemporary atomically moves .partial into the final .audio path.
func (f *FileStore) CommitTemporary(feedKey core.FeedKey, episodeKey core.EpisodeKey) (relative string, size int64, err error) {
	rel := RelativePath(feedKey, episodeKey)
	tmp := f.TemporaryPath(feedKey, episodeKey)
	dst := f.absolute(rel)
	if err := os.Rename(tmp, dst); err != nil {
		return "", 0, err
	}
	info, err := os.Stat(dst)
	if err != nil {
		return rel, 0, err
	}
	return rel, info.Size(), nil
}

// ListRelativeFiles lists names directly under the audio root.
func (f *FileStore) ListRelativeFiles() ([]string, error) {
	entries, err := os.ReadDir(f.Root)
	if err != nil {
		return nil, err
	}
	var out []string
	for _, e := range entries {
		if e.IsDir() {
			continue
		}
		out = append(out, e.Name())
	}
	return out, nil
}
