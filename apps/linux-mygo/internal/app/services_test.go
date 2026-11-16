package app

import "testing"

func TestNewServicesStage(t *testing.T) {
	s := NewServices()
	if got := s.StageLabel(); got != "L0" {
		t.Fatalf("StageLabel() = %q, want L0", got)
	}
}
