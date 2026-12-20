package core

import (
	"fmt"
	"testing"
)

func verifyFeedAddress(t *testing.T, raw, expected string) {
	t.Helper()
	actual, err := CanonicalFeedURL(raw)
	if err != nil || actual != expected {
		t.Fatalf("%q => %q, %v; want %q", raw, actual, err, expected)
	}
}

func TestCanonicalFeedURLIPv6Literal(t *testing.T) {
	verifyFeedAddress(t, "HTTPS://[2001:DB8::A]/Feed", "https://[2001:db8::a]/Feed")
	verifyFeedAddress(t, "http://[::1]", "http://[::1]")
}

func TestCanonicalFeedURLIPv6DefaultPorts(t *testing.T) {
	verifyFeedAddress(t, "http://[::1]:80/#f", "http://[::1]/")
	verifyFeedAddress(t, "https://[::1]:443/a", "https://[::1]/a")
}

func TestCanonicalFeedURLIPv6NonDefaultPorts(t *testing.T) {
	verifyFeedAddress(t, "https://[::1]:80/a", "https://[::1]:80/a")
	verifyFeedAddress(t, "http://[::ffff:192.0.2.1]:8080/", "http://[::ffff:192.0.2.1]:8080/")
}

func TestCanonicalFeedURLBareIPv6(t *testing.T) {
	verifyFeedAddress(t, "\u2003[2001:db8::1]:8443/F#x\n", "https://[2001:db8::1]:8443/F")
}

func TestCanonicalFeedURLIPv6Escaping(t *testing.T) {
	verifyFeedAddress(t, "https://User:P%40ss@[::1]:443/A%2Fb?Q=2&Q=1#x", "https://User:P%40ss@[::1]/A%2Fb?Q=2&Q=1")
}

func TestCanonicalFeedURLHostAndErrorCompatibility(t *testing.T) {
	verifyFeedAddress(t, "EXAMPLE.com:443/A", "https://example.com/A")
	verifyFeedAddress(t, "http://127.0.0.1:81/f", "http://127.0.0.1:81/f")
	for input, code := range map[string]string{" ": "empty-url", "ftp://[::1]": "unsupported-scheme", "https://[::1": "invalid-url", "http:///x": "invalid-url"} {
		_, err := CanonicalFeedURL(input)
		if ce, ok := err.(*ContractError); !ok || ce.Code != code {
			t.Fatalf("%q => %v, want %s", input, err, code)
		}
	}
}

func TestCanonicalFeedURLIPv6RoundTrip(t *testing.T) {
	for i := 1; i <= 256; i++ {
		canonical := fmt.Sprintf("https://[2001:db8::%x]:%d/F?x=1&x=2", i, 8000+i)
		key, got, err := FeedKeyFromRawURL(canonical + "#x")
		if err != nil || got != canonical || key != FeedKeyFromCanonical(canonical) {
			t.Fatalf("%q => %q, %v", canonical, got, err)
		}
		verifyFeedAddress(t, got, canonical)
	}
}
