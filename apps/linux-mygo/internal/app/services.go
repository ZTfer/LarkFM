// Package app owns process-scoped services that outlive any single window
// or page. L0 only holds a marker; L1+ will inject persistence, feeds,
// playback, downloads and sync behind interfaces defined in internal/core.
package app

// Stage is the delivery stage currently wired into the binary.
const Stage = "L0"

// Services is the long-lived application facade. UI and background work
// should depend on this type (or on interfaces it exposes), not on
// concrete drivers in persistence/playback packages.
type Services struct {
	stage string
}

// NewServices builds the default process services for a desktop session.
func NewServices() *Services {
	return &Services{stage: Stage}
}

// StageLabel returns the human-readable delivery stage shown in the shell.
func (s *Services) StageLabel() string {
	if s == nil || s.stage == "" {
		return Stage
	}
	return s.stage
}
