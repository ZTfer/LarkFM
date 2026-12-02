import Foundation
import LarkFMCore

public enum RSSFeedParser: Sendable {
    fileprivate static let itunesURI = "http://www.itunes.com/dtds/podcast-1.0.dtd"
    fileprivate static let contentURI = "http://purl.org/rss/1.0/modules/content/"
    fileprivate static let dublinCoreURI = "http://purl.org/dc/elements/1.1/"

    public static func parse(data: Data, fetchedAt: Date = Date()) throws -> ParsedFeed {
        if looksLikeHTML(data) {
            throw FeedContractError.unsupportedFeed
        }

        let delegate = RSSParserDelegate(fetchedAt: fetchedAt)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate

        guard parser.parse() else {
            if delegate.detectedAtom {
                throw FeedContractError.unsupportedFeed
            }
            throw FeedContractError.malformedXML
        }

        if delegate.detectedAtom {
            throw FeedContractError.unsupportedFeed
        }
        guard delegate.foundRSSChannel else {
            throw FeedContractError.unsupportedFeed
        }
        if let error = delegate.fatalError {
            throw error
        }

        return delegate.makeFeed()
    }

    private static func looksLikeHTML(_ data: Data) -> Bool {
        guard let prefix = String(data: data.prefix(256), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        else {
            return false
        }
        return prefix.hasPrefix("<!doctype html") || prefix.hasPrefix("<html")
    }
}

private final class RSSParserDelegate: NSObject, XMLParserDelegate, @unchecked Sendable {
    let fetchedAt: Date
    var foundRSSChannel = false
    var detectedAtom = false
    var fatalError: FeedContractError?

    private var path: [String] = []
    private var textBuffer = ""
    private var currentAttributes: [String: String] = [:]

    private var channelTitle = ""
    private var channelLink: String?
    private var channelDescription = ""
    private var channelAuthor: String?
    private var channelArtwork: String?

    private var item: ItemDraft?
    private var episodes: [ParsedEpisode] = []
    private var skippedCount = 0

    init(fetchedAt: Date) {
        self.fetchedAt = fetchedAt
    }

    func makeFeed() -> ParsedFeed {
        ParsedFeed(
            title: channelTitle,
            link: optionalString(channelLink),
            summary: channelDescription,
            author: optionalString(channelAuthor),
            artworkURL: optionalString(channelArtwork),
            episodes: episodes,
            skippedCount: skippedCount,
            fetchedAt: fetchedAt
        )
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = elementName
        let ns = namespaceURI ?? ""
        path.append(local)
        textBuffer = ""
        currentAttributes = attributeDict

        if local == "feed", ns.contains("Atom") || ns == "http://www.w3.org/2005/Atom" {
            detectedAtom = true
        }
        if local == "channel", isRSSPath {
            foundRSSChannel = true
        }
        if local == "item", isInChannel {
            item = ItemDraft()
        }
        if local == "image", ns == RSSFeedParser.itunesURI || qualifiedName?.hasPrefix("itunes:") == true {
            if isInItem, path.dropLast().last == "item" {
                if let href = optionalString(attributeDict["href"]), let url = URL(string: href),
                   url.host != nil, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                    item?.artworkURL = href
                }
            } else if isInChannel, item == nil {
                channelArtwork = attributeDict["href"]
            }
        }
        if local == "enclosure", isInItem {
            item?.enclosureURL = attributeDict["url"]
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let string = String(data: CDATABlock, encoding: .utf8) {
            textBuffer += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName: String?
    ) {
        let local = elementName
        let ns = namespaceURI ?? ""
        let text = textBuffer
        defer {
            if !path.isEmpty { path.removeLast() }
            textBuffer = ""
            currentAttributes = [:]
        }

        if local == "item", isInChannel {
            finishItem()
            return
        }

        if item != nil {
            applyItemField(local: local, namespaceURI: ns, text: text)
            return
        }

        if isInChannel {
            applyChannelField(local: local, namespaceURI: ns, text: text)
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        if detectedAtom {
            fatalError = .unsupportedFeed
        } else if !foundRSSChannel {
            // Distinguishing HTML already handled; treat as malformed unless atom flagged.
            fatalError = fatalError ?? .malformedXML
        } else {
            fatalError = .malformedXML
        }
    }

    private var isRSSPath: Bool {
        path.contains("rss") || path.first == "channel"
    }

    private var isInChannel: Bool {
        path.contains("channel")
    }

    private var isInItem: Bool {
        path.contains("item")
    }

    private func applyChannelField(local: String, namespaceURI: String, text: String) {
        switch (local, namespaceURI) {
        case ("title", ""):
            channelTitle = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case ("link", ""):
            channelLink = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case ("description", ""):
            channelDescription = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case ("author", RSSFeedParser.itunesURI):
            channelAuthor = optionalString(text)
        case ("creator", RSSFeedParser.dublinCoreURI):
            if channelAuthor == nil {
                channelAuthor = optionalString(text)
            }
        default:
            break
        }
    }

    private func applyItemField(local: String, namespaceURI: String, text: String) {
        guard var item else { return }
        switch (local, namespaceURI) {
        case ("title", ""):
            item.title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case ("guid", ""):
            item.guid = optionalString(text)
        case ("link", ""):
            item.link = optionalString(text)
        case ("description", ""):
            item.summary = optionalString(text)
        case ("encoded", RSSFeedParser.contentURI):
            item.encodedContent = optionalString(text)
        case ("pubDate", ""):
            item.pubDate = RSSDateParser.parse(text)
        case ("duration", RSSFeedParser.itunesURI):
            item.durationMs = RSSDateParser.parseDurationMilliseconds(text)
        case ("creator", RSSFeedParser.dublinCoreURI), ("author", RSSFeedParser.itunesURI):
            item.author = optionalString(text)
        default:
            break
        }
        self.item = item
    }

    private func finishItem() {
        guard let draft = item else { return }
        item = nil
        guard let key = EpisodeKey.resolve(
            guid: draft.guid,
            link: draft.link,
            enclosureURL: draft.enclosureURL,
            title: draft.title,
            pubDate: draft.pubDate
        ) else {
            skippedCount += 1
            return
        }
        episodes.append(
            ParsedEpisode(
                episodeKey: key,
                title: draft.title ?? "",
                guid: draft.guid,
                link: draft.link,
                enclosureURL: draft.enclosureURL,
                pubDate: draft.pubDate,
                durationMs: draft.durationMs,
                summary: draft.summary ?? draft.encodedContent,
                author: draft.author,
                artworkURL: draft.artworkURL
            )
        )
    }

    private func optionalString(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private struct ItemDraft {
    var title: String?
    var guid: String?
    var link: String?
    var enclosureURL: String?
    var pubDate: Date?
    var durationMs: Int?
    var summary: String?
    var encodedContent: String?
    var author: String?
    var artworkURL: String?
}

enum RSSDateParser {
    static func parse(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let rfc = DateFormatter()
        rfc.locale = Locale(identifier: "en_US_POSIX")
        rfc.timeZone = TimeZone(secondsFromGMT: 0)
        rfc.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        if let date = rfc.date(from: trimmed) { return date }

        rfc.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = rfc.date(from: trimmed) { return date }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: trimmed)
    }

    static func parseDurationMilliseconds(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        if let seconds = Int(trimmed) {
            return seconds * 1000
        }
        let parts = trimmed.split(separator: ":").map(String.init)
        guard parts.count >= 2, parts.count <= 3 else { return nil }
        let ints = parts.compactMap(Int.init)
        guard ints.count == parts.count else { return nil }
        let seconds: Int
        if ints.count == 3 {
            seconds = ints[0] * 3600 + ints[1] * 60 + ints[2]
        } else {
            seconds = ints[0] * 60 + ints[1]
        }
        return seconds * 1000
    }
}
