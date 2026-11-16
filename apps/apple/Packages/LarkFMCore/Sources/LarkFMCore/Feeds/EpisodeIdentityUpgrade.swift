import Foundation

/// Pure helpers for GUID-later identity upgrade (native-v1 M2-06).
public enum EpisodeIdentityUpgrade: Sendable {
    public struct ExistingEpisode: Hashable, Sendable {
        public let episodeKey: EpisodeKey
        public let guid: String?
        public let link: String?
        public let enclosureURL: String?
        public let title: String
        public let pubDate: Date?

        public init(
            episodeKey: EpisodeKey,
            guid: String?,
            link: String?,
            enclosureURL: String?,
            title: String,
            pubDate: Date?
        ) {
            self.episodeKey = episodeKey
            self.guid = guid
            self.link = link
            self.enclosureURL = enclosureURL
            self.title = title
            self.pubDate = pubDate
        }
    }

    /// When `incoming` has a GUID key, find a unique non-GUID existing row that matches by link/enclosure/title-date.
    public static func uniqueUpgradeCandidate(
        incoming: ParsedEpisode,
        existing: [ExistingEpisode]
    ) -> ExistingEpisode? {
        guard incoming.episodeKey.source == .guid else { return nil }
        if existing.contains(where: { $0.episodeKey == incoming.episodeKey }) {
            return nil
        }

        let matches = existing.filter { row in
            guard row.episodeKey.source != .guid else { return false }
            return matchesSecondaryIdentity(incoming: incoming, existing: row)
        }
        return matches.count == 1 ? matches[0] : nil
    }

    public static func matchesSecondaryIdentity(
        incoming: ParsedEpisode,
        existing: ExistingEpisode
    ) -> Bool {
        if let link = normalized(incoming.link), let existingLink = normalized(existing.link),
           link == existingLink {
            return true
        }
        if let enc = enclosureIdentityStem(incoming.enclosureURL),
           let existingEnc = enclosureIdentityStem(existing.enclosureURL),
           enc == existingEnc {
            return true
        }
        if !incoming.title.isEmpty,
           incoming.title == existing.title,
           let a = incoming.pubDate,
           let b = existing.pubDate,
           EpisodeKey.hashMaterialDate(a) == EpisodeKey.hashMaterialDate(b) {
            return true
        }
        return false
    }

    /// Strip common signed-query noise for enclosure equality when GUID/link already identify the item.
    public static func enclosureIdentityStem(_ raw: String?) -> String? {
        guard let raw = normalized(raw), let url = URL(string: raw) else { return nil }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.query = nil
        components?.fragment = nil
        return components?.string ?? raw
    }

    private static func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
