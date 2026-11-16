import Foundation
import Testing
@testable import LarkFMCore

@Test func searchMatchingChineseSubstring() {
    #expect(SearchMatching.matches(title: "张三的播客日记", query: "播客"))
    #expect(!SearchMatching.matches(title: "张三的播客日记", query: "李四"))
}

@Test func searchMatchingLatinCaseInsensitive() {
    #expect(SearchMatching.matches(title: "Swift Concurrency Deep Dive", query: "swift"))
    #expect(SearchMatching.matches(title: "Swift Concurrency Deep Dive", query: "CONCURRENCY"))
    #expect(!SearchMatching.matches(title: "Swift Concurrency Deep Dive", query: "kotlin"))
}

@Test func searchMatchingEmptyQueryRejected() {
    #expect(!SearchMatching.matches(title: "Anything", query: "  "))
}

@Test func downloadFileNamingIsStable() {
    let feed = FeedKey(rawValue: "feed-a")
    let episode = EpisodeKey(rawValue: "ep-1", source: .guid)
    let path = DownloadFileNaming.relativePath(feedKey: feed, episodeKey: episode)
    #expect(path.hasSuffix(".audio"))
    #expect(path == DownloadFileNaming.relativePath(feedKey: feed, episodeKey: episode))
    #expect(path != DownloadFileNaming.relativePath(
        feedKey: feed,
        episodeKey: EpisodeKey(rawValue: "ep-2", source: .guid)
    ))
}
