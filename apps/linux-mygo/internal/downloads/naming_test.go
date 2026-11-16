package downloads

import (
	"testing"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

func TestRelativePathStableAndDistinct(t *testing.T) {
	feed := core.FeedKey{Raw: "feed-a"}
	ep1 := core.EpisodeKey{Raw: "ep-1"}
	ep2 := core.EpisodeKey{Raw: "ep-2"}

	a := RelativePath(feed, ep1)
	b := RelativePath(feed, ep1)
	c := RelativePath(feed, ep2)
	if a != b {
		t.Fatalf("unstable %s vs %s", a, b)
	}
	if a == c {
		t.Fatalf("collision %s", a)
	}
	if len(a) < 10 || a[len(a)-6:] != ".audio" {
		t.Fatalf("bad name %s", a)
	}
	tmp := TemporaryRelativePath(feed, ep1)
	if tmp != a+".partial" {
		t.Fatalf("tmp %s", tmp)
	}
}
