package sync

import (
	"os"
	"strings"
)

// Config holds Supabase client settings.
type Config struct {
	URL     string
	AnonKey string
}

// LoadConfigFromEnv reads SUPABASE_URL and SUPABASE_ANON_KEY.
func LoadConfigFromEnv() Config {
	return Config{
		URL:     strings.TrimSpace(os.Getenv("SUPABASE_URL")),
		AnonKey: strings.TrimSpace(os.Getenv("SUPABASE_ANON_KEY")),
	}
}

// IsConfigured reports whether credentials look real (not empty / placeholder).
func (c Config) IsConfigured() bool {
	if c.URL == "" || c.AnonKey == "" {
		return false
	}
	lowerURL := strings.ToLower(c.URL)
	lowerKey := strings.ToLower(c.AnonKey)
	if strings.Contains(lowerURL, "your_project") || strings.Contains(lowerURL, "placeholder") {
		return false
	}
	if strings.Contains(lowerKey, "your_") || strings.Contains(lowerKey, "placeholder") {
		return false
	}
	return strings.HasPrefix(lowerURL, "http://") || strings.HasPrefix(lowerURL, "https://")
}
