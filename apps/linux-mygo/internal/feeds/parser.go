package feeds

import (
	"bytes"
	"encoding/xml"
	"io"
	"strings"
	"time"

	"github.com/ZTfer/LarkFM/apps/linux-mygo/internal/core"
)

const (
	itunesURI     = "http://www.itunes.com/dtds/podcast-1.0.dtd"
	dublinCoreURI = "http://purl.org/dc/elements/1.1/"
	atomURI       = "http://www.w3.org/2005/Atom"
)

type itemDraft struct {
	title        string
	guid         string
	link         string
	enclosureURL string
	pubDate      *time.Time
	durationMs   *int
	summary      string
	author       string
}

// ParseRSS parses RSS 2.0 bytes into a normalized ParsedFeed.
func ParseRSS(data []byte, fetchedAt time.Time) (core.ParsedFeed, error) {
	if fetchedAt.IsZero() {
		fetchedAt = time.Now().UTC()
	}
	if looksLikeHTML(data) {
		return core.ParsedFeed{}, core.ErrUnsupportedFeed()
	}

	dec := xml.NewDecoder(bytes.NewReader(data))
	dec.Strict = true
	dec.CharsetReader = func(charset string, input io.Reader) (io.Reader, error) {
		return input, nil
	}

	type frame struct {
		name  xml.Name
		text  *strings.Builder
		attrs []xml.Attr
	}

	var (
		stack          []frame
		path           []xml.Name
		foundChannel   bool
		detectedAtom   bool
		channelTitle   string
		channelLink    string
		channelDesc    string
		channelAuthor  string
		channelArtwork string
		item           *itemDraft
		episodes       []core.ParsedEpisode
		skipped        int
	)

	finishItem := func() {
		if item == nil {
			return
		}
		draft := item
		item = nil
		guid := optionalString(draft.guid)
		link := optionalString(draft.link)
		enc := optionalString(draft.enclosureURL)
		title := optionalString(draft.title)
		summary := optionalString(draft.summary)
		author := optionalString(draft.author)
		key := core.ResolveEpisodeKey(guid, link, enc, title, draft.pubDate)
		if key == nil {
			skipped++
			return
		}
		titleStr := ""
		if title != nil {
			titleStr = *title
		}
		episodes = append(episodes, core.ParsedEpisode{
			EpisodeKey:   *key,
			Title:        titleStr,
			GUID:         guid,
			Link:         link,
			EnclosureURL: enc,
			PubDate:      draft.pubDate,
			DurationMs:   draft.durationMs,
			Summary:      summary,
			Author:       author,
		})
	}

	for {
		tok, err := dec.Token()
		if err == io.EOF {
			break
		}
		if err != nil {
			if detectedAtom {
				return core.ParsedFeed{}, core.ErrUnsupportedFeed()
			}
			return core.ParsedFeed{}, core.ErrMalformedXML()
		}

		switch t := tok.(type) {
		case xml.StartElement:
			path = append(path, t.Name)
			stack = append(stack, frame{name: t.Name, text: new(strings.Builder), attrs: t.Attr})
			local := t.Name.Local
			space := t.Name.Space

			if local == "feed" && (space == atomURI || strings.Contains(strings.ToLower(space), "atom")) {
				detectedAtom = true
			}
			if local == "channel" && inRSS(path) {
				foundChannel = true
			}
			if local == "item" && inChannel(path) {
				item = &itemDraft{}
			}
			if local == "image" && space == itunesURI && inChannel(path) && item == nil {
				if href := attrFrom(t.Attr, "href"); href != "" {
					channelArtwork = href
				}
			}
			if local == "enclosure" && item != nil {
				if u := attrFrom(t.Attr, "url"); u != "" {
					item.enclosureURL = u
				}
			}

		case xml.CharData:
			if len(stack) == 0 || stack[len(stack)-1].text == nil {
				continue
			}
			stack[len(stack)-1].text.Write(t)

		case xml.EndElement:
			if len(stack) == 0 || len(path) == 0 {
				continue
			}
			fr := stack[len(stack)-1]
			stack = stack[:len(stack)-1]
			path = path[:len(path)-1]
			text := ""
			if fr.text != nil {
				text = fr.text.String()
			}
			local := fr.name.Local
			space := fr.name.Space

			if local == "item" && inChannel(path) {
				finishItem()
				continue
			}
			if item != nil {
				applyItemField(item, local, space, text)
				continue
			}
			if inChannel(path) {
				applyChannelField(&channelTitle, &channelLink, &channelDesc, &channelAuthor, local, space, text)
			}
		}
	}

	if detectedAtom {
		return core.ParsedFeed{}, core.ErrUnsupportedFeed()
	}
	if !foundChannel {
		return core.ParsedFeed{}, core.ErrUnsupportedFeed()
	}

	return core.ParsedFeed{
		Title:        channelTitle,
		Link:         optionalString(channelLink),
		Summary:      channelDesc,
		Author:       optionalString(channelAuthor),
		ArtworkURL:   optionalString(channelArtwork),
		Episodes:     episodes,
		SkippedCount: skipped,
		FetchedAt:    fetchedAt,
	}, nil
}

func applyChannelField(title, link, desc, author *string, local, space, text string) {
	switch {
	case local == "title" && space == "":
		*title = strings.TrimSpace(text)
	case local == "link" && space == "":
		*link = strings.TrimSpace(text)
	case local == "description" && space == "":
		*desc = strings.TrimSpace(text)
	case local == "author" && space == itunesURI:
		if v := optionalString(text); v != nil {
			*author = *v
		}
	case local == "creator" && space == dublinCoreURI:
		if *author == "" {
			if v := optionalString(text); v != nil {
				*author = *v
			}
		}
	}
}

func applyItemField(item *itemDraft, local, space, text string) {
	switch {
	case local == "title" && space == "":
		item.title = strings.TrimSpace(text)
	case local == "guid" && space == "":
		if v := optionalString(text); v != nil {
			item.guid = *v
		}
	case local == "link" && space == "":
		if v := optionalString(text); v != nil {
			item.link = *v
		}
	case local == "description" && space == "":
		if v := optionalString(text); v != nil {
			item.summary = *v
		}
	case local == "pubDate" && space == "":
		item.pubDate = parsePubDate(text)
	case local == "duration" && space == itunesURI:
		item.durationMs = parseDurationMs(text)
	case (local == "creator" && space == dublinCoreURI) || (local == "author" && space == itunesURI):
		if v := optionalString(text); v != nil {
			item.author = *v
		}
	}
}

func looksLikeHTML(data []byte) bool {
	prefix := strings.ToLower(strings.TrimSpace(string(data)))
	if len(prefix) > 256 {
		prefix = prefix[:256]
	}
	return strings.HasPrefix(prefix, "<!doctype html") || strings.HasPrefix(prefix, "<html")
}

func inRSS(path []xml.Name) bool {
	for _, n := range path {
		if n.Local == "rss" {
			return true
		}
	}
	return len(path) > 0 && path[0].Local == "channel"
}

func inChannel(path []xml.Name) bool {
	for _, n := range path {
		if n.Local == "channel" {
			return true
		}
	}
	return false
}

func optionalString(value string) *string {
	trimmed := strings.TrimSpace(value)
	if trimmed == "" {
		return nil
	}
	return &trimmed
}

func attrFrom(attrs []xml.Attr, key string) string {
	for _, a := range attrs {
		if a.Name.Local == key {
			return a.Value
		}
	}
	return ""
}
