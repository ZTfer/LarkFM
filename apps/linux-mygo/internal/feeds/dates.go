package feeds

import (
	"strconv"
	"strings"
	"time"
)

func parsePubDate(raw string) *time.Time {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return nil
	}
	layouts := []string{
		time.RFC1123Z,
		time.RFC1123,
		"Mon, 02 Jan 2006 15:04:05 MST",
		"Mon, 2 Jan 2006 15:04:05 MST",
		"Mon, 02 Jan 2006 15:04:05 -0700",
		time.RFC3339,
	}
	for _, layout := range layouts {
		if t, err := time.Parse(layout, trimmed); err == nil {
			u := t.UTC()
			return &u
		}
	}
	return nil
}

func parseDurationMs(raw string) *int {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return nil
	}
	if seconds, err := strconv.Atoi(trimmed); err == nil {
		ms := seconds * 1000
		return &ms
	}
	parts := strings.Split(trimmed, ":")
	if len(parts) < 2 || len(parts) > 3 {
		return nil
	}
	ints := make([]int, 0, len(parts))
	for _, p := range parts {
		n, err := strconv.Atoi(p)
		if err != nil {
			return nil
		}
		ints = append(ints, n)
	}
	var seconds int
	if len(ints) == 3 {
		seconds = ints[0]*3600 + ints[1]*60 + ints[2]
	} else {
		seconds = ints[0]*60 + ints[1]
	}
	ms := seconds * 1000
	return &ms
}
