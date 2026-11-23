import Foundation
import SwiftData

/// SchemaV6 (M4): download assets/jobs + per-subscription auto-download flags.
///
/// `EpisodeRecord` is frozen here, without `contentUpdatedAt`. That field was added
/// on the live model after stores had already been stamped 6.0.0. Sharing the live
/// class would change this stage's checksum, and SwiftData then refuses the store
/// as an unknown model version.
public enum LarkFMSchemaV6: VersionedSchema {
    public static let versionIdentifier = Schema.Version(6, 0, 0)

    @Model
    public final class EpisodeRecord {
        @Attribute(.unique) public var compositeKey: String
        public var feedKey: String
        public var episodeKey: String
        public var identitySourceRaw: String
        public var title: String
        public var guid: String?
        public var link: String?
        public var enclosureURL: String?
        public var pubDate: Date?
        public var durationMs: Int?
        public var summary: String?
        public var author: String?

        public init(
            feedKey: String,
            episodeKey: String,
            identitySourceRaw: String,
            title: String,
            guid: String? = nil,
            link: String? = nil,
            enclosureURL: String? = nil,
            pubDate: Date? = nil,
            durationMs: Int? = nil,
            summary: String? = nil,
            author: String? = nil
        ) {
            self.compositeKey = "\(feedKey)|\(episodeKey)"
            self.feedKey = feedKey
            self.episodeKey = episodeKey
            self.identitySourceRaw = identitySourceRaw
            self.title = title
            self.guid = guid
            self.link = link
            self.enclosureURL = enclosureURL
            self.pubDate = pubDate
            self.durationMs = durationMs
            self.summary = summary
            self.author = author
        }
    }

    public static var models: [any PersistentModel.Type] {
        [
            FeedRecord.self,
            SubscriptionRecord.self,
            EpisodeRecord.self,
            FeedAliasRecord.self,
            EpisodeStateRecord.self,
            QueueEntryRecord.self,
            FavoriteRecord.self,
            ListeningHistoryRecord.self,
            DownloadAssetRecord.self,
            DownloadJobRecord.self,
        ]
    }
}
