package playback

// Engine is a replaceable audio backend. Tests use FakeEngine; production
// uses MyGoEngine (file/HTTP → MyGo audio stream).
type Engine interface {
	Load(url string) error
	Play() error
	Pause() error
	SeekMs(positionMs int) error
	PositionMs() int
	DurationMs() int
	Playing() bool
	Close() error
}
