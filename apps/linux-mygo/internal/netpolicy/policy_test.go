package netpolicy

import "testing"

func TestValidateAllowsPublicHTTPS(t *testing.T) {
	if err := Validate("https://cdn.example.com/ep.mp3"); err != nil {
		t.Fatal(err)
	}
}

func TestValidateRejectsPrivateTargets(t *testing.T) {
	blocked := []string{
		"http://127.0.0.1/feed",
		"http://10.1.2.3/feed",
		"http://192.168.0.8/a.mp3",
		"http://169.254.169.254/latest",
		"http://localhost/feed",
		"https://speaker.local/feed",
		"file:///etc/passwd",
	}
	for _, raw := range blocked {
		if err := Validate(raw); err == nil {
			t.Fatalf("expected %s to be rejected", raw)
		}
	}
}
