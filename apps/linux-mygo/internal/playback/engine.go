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
	SetOnEnd(fn func())
	Buffering() bool
	// Warm starts fetching url without interrupting current playback.
	Warm(url string)
	// DropWarm cancels any in-flight warm fetch.
	DropWarm()
	// SetRate sets playback speed (1 = normal). Pitch is preserved when possible.
	SetRate(rate float64)
}
