# LarkFM macOS 原生客户端实施计划（一）：工程基础与 Feed 订阅

> 已停止执行：此计划基于已取代的 macOS 设计。请按 [全原生客户端技术方案](../specs/2026-10-29-native-platform-architecture.md) 重新拆解阶段计划，不直接执行下文步骤或复制示例代码。下文仅保留历史记录。

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 建立 macOS 原生客户端的可构建工程、SwiftData 本地库与完整的 RSS 订阅链路（抓取、解析、预览、入库、刷新）。

**Architecture:** 三个本地 Swift Package（`LarkFMKit` 纯逻辑、`LarkFMData` SwiftData 与网络、`LarkFMDesign` 设计常量）+ 薄 app target。领域逻辑不依赖 UI；SwiftData 是唯一本地模型，UI 通过 `@Query` 读取，写入通过 `LarkFMData` 的仓储完成。

**Tech Stack:** Swift 6、SwiftUI、SwiftData、Foundation `XMLParser`、`URLSession`、Swift Testing、Xcode 16+、macOS 14.6。

**Spec:** [docs/superpowers/specs/2026-10-29-apple-macos-native-design.md](../specs/2026-10-29-apple-macos-native-design.md)

## Global Constraints

- 最低部署目标：macOS 14.6；三个 Package 的 `platforms` 声明为 `.macOS(.v14)`。
- `SWIFT_VERSION = 6.0`，`SWIFT_STRICT_CONCURRENCY = complete`；跨 actor 传递的类型必须 `Sendable`。
- 只使用系统框架：SwiftUI、SwiftData、AVFoundation、Foundation；不引入任何第三方包。
- 不实现 iCloud/CloudKit 与 Supabase 同步；不添加相关 capability、字段或登录 UI。
- App Sandbox 保持开启；新增 `com.apple.security.network.client` entitlement。
- iOS target 保留但不纳入本轮构建验收；macOS 专属 API 用 `#if os(macOS)` 隔离。
- 解析器不得注入中文兜底文案；缺失值保持空串或 `nil`，由 UI 使用 String Catalog 的本地化文案。
- 时间统一存 `Date`；展示层按本地时区格式化。
- 契约夹具位于 `packages/contracts/feeds/cases/`，是解析行为的唯一验收依据。
- 除非用户明确授权，不创建 git commit；每个任务结束时只执行 `git add`，停在已暂存状态。
- 文件统一 LF 换行；文件名不得包含 `: * ? " < > |`。

## File Structure

```text
apps/apple/
├── LarkFM.xcodeproj/
├── LarkFM/
│   ├── MyApp.swift                         # App 入口（修改）
│   ├── ContentView.swift                   # RootView 与占位设置页（修改）
│   ├── LarkFM.entitlements                 # 新增
│   ├── App/
│   │   └── RefreshScheduler.swift          # 新增
│   └── Features/
│       ├── Subscriptions/
│       │   ├── SubscriptionListView.swift  # 新增
│       │   └── AddFeedView.swift           # 新增
│       └── Library/
│           └── PodcastDetailView.swift     # 新增
└── Packages/
    ├── LarkFMKit/
    │   ├── Package.swift
    │   ├── Sources/LarkFMKit/
    │   │   ├── LarkFMKit.swift
    │   │   └── Feed/
    │   │       ├── ParsedFeed.swift
    │   │       ├── FeedParseError.swift
    │   │       ├── FeedParser.swift
    │   │       ├── FeedDateParser.swift
    │   │       ├── DurationParser.swift
    │   │       ├── GUIDNormalizer.swift
    │   │       ├── FeedURL.swift
    │   │       └── FeedRefresh.swift
    │   └── Tests/LarkFMKitTests/
    │       ├── Support/FixtureLoader.swift
    │       ├── SmokeTests.swift
    │       ├── FeedParserTests.swift
    │       └── FeedRefreshTests.swift
    ├── LarkFMData/
    │   ├── Package.swift
    │   ├── Sources/LarkFMData/
    │   │   ├── Models/Podcast.swift
    │   │   ├── Models/Episode.swift
    │   │   ├── Models/PlaybackRecord.swift
    │   │   ├── Models/Favorite.swift
    │   │   ├── Models/QueueItem.swift
    │   │   ├── Models/Schema.swift
    │   │   ├── Models/LarkFMStore.swift
    │   │   ├── Feed/FeedFetcher.swift
    │   │   ├── Feed/FeedRepository.swift
    │   │   ├── Feed/FeedRefreshCoordinator.swift
    │   │   └── Feed/FeedRefreshApplier.swift
    │   └── Tests/LarkFMDataTests/
    │       ├── SchemaTests.swift
    │       ├── FeedFetcherTests.swift
    │       ├── FeedRepositoryTests.swift
    │       └── FeedRefreshCoordinatorTests.swift
    └── LarkFMDesign/
        ├── Package.swift
        └── Sources/LarkFMDesign/LarkFMDesign.swift

packages/contracts/feeds/cases/
├── rss-basic/
│   ├── meta.json
│   ├── input.xml
│   └── expected.json
├── rss-missing-guid/{meta.json,input.xml}
├── rss-duplicate-guid/{meta.json,input.xml}
├── rss-itunes/{meta.json,input.xml}
├── rss-dates/{meta.json,input.xml}
├── rss-duration/{meta.json,input.xml}
├── rss-cdata/{meta.json,input.xml}
├── rss-empty-channel/{meta.json,input.xml}
├── rss-malformed/{meta.json,input.xml}
└── rss-utf16/{meta.json,input.xml}
```

---

### Task 1: 创建三个本地 Swift Package

**Files:**
- Create: `apps/apple/Packages/LarkFMKit/Package.swift`
- Create: `apps/apple/Packages/LarkFMKit/Sources/LarkFMKit/LarkFMKit.swift`
- Create: `apps/apple/Packages/LarkFMKit/Tests/LarkFMKitTests/SmokeTests.swift`
- Create: `apps/apple/Packages/LarkFMData/Package.swift`
- Create: `apps/apple/Packages/LarkFMData/Sources/LarkFMData/LarkFMData.swift`
- Create: `apps/apple/Packages/LarkFMDesign/Package.swift`
- Create: `apps/apple/Packages/LarkFMDesign/Sources/LarkFMDesign/LarkFMDesign.swift`

**Interfaces:**
- Consumes: 无
- Produces: 库产品 `LarkFMKit`、`LarkFMData`、`LarkFMDesign`；后续任务的源码目录与测试 target。

- [ ] **Step 1: 创建 `LarkFMKit/Package.swift`**

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LarkFMKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LarkFMKit", targets: ["LarkFMKit"])
    ],
    targets: [
        .target(name: "LarkFMKit"),
        .testTarget(name: "LarkFMKitTests", dependencies: ["LarkFMKit"])
    ]
)
```

- [ ] **Step 2: 创建 `LarkFMKit` 源码与冒烟测试**

`Sources/LarkFMKit/LarkFMKit.swift`：

```swift
public enum LarkFMKit {
    public static let version = "0.1.0"
}
```

`Tests/LarkFMKitTests/SmokeTests.swift`：

```swift
import Testing
@testable import LarkFMKit

@Test func packageSmokeTest() {
    #expect(LarkFMKit.version == "0.1.0")
}
```

- [ ] **Step 3: 创建 `LarkFMData/Package.swift`**

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LarkFMData",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LarkFMData", targets: ["LarkFMData"])
    ],
    dependencies: [
        .package(path: "../LarkFMKit")
    ],
    targets: [
        .target(name: "LarkFMData", dependencies: ["LarkFMKit"]),
        .testTarget(name: "LarkFMDataTests", dependencies: ["LarkFMData"])
    ]
)
```

`Sources/LarkFMData/LarkFMData.swift`：

```swift
public enum LarkFMData {
    public static let version = "0.1.0"
}
```

- [ ] **Step 4: 创建 `LarkFMDesign/Package.swift`**

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LarkFMDesign",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LarkFMDesign", targets: ["LarkFMDesign"])
    ],
    targets: [
        .target(name: "LarkFMDesign")
    ]
)
```

`Sources/LarkFMDesign/LarkFMDesign.swift`：

```swift
import SwiftUI

public enum LarkFMDesign {
    public enum Spacing {
        public static let xs: CGFloat = 4
        public static let s: CGFloat = 8
        public static let m: CGFloat = 12
        public static let l: CGFloat = 16
    }
}
```

- [ ] **Step 5: 构建并运行冒烟测试**

Run:

```bash
cd apps/apple
swift test --package-path Packages/LarkFMKit
swift build --package-path Packages/LarkFMData
swift build --package-path Packages/LarkFMDesign
```

Expected: 三条命令全部退出码 0；`swift test` 输出 `Test run with 1 test passed` 或等价的通过信息。

- [ ] **Step 6: 暂存改动**

```bash
git add apps/apple/Packages
```

---

### Task 2: SwiftData 模型、SchemaV1 与内存容器

**Files:**
- Create: `apps/apple/Packages/LarkFMData/Sources/LarkFMData/Models/Podcast.swift`
- Create: `apps/apple/Packages/LarkFMData/Sources/LarkFMData/Models/Episode.swift`
- Create: `apps/apple/Packages/LarkFMData/Sources/LarkFMData/Models/PlaybackRecord.swift`
- Create: `apps/apple/Packages/LarkFMData/Sources/LarkFMData/Models/Favorite.swift`
- Create: `apps/apple/Packages/LarkFMData/Sources/LarkFMData/Models/QueueItem.swift`
- Create: `apps/apple/Packages/LarkFMData/Sources/LarkFMData/Models/Schema.swift`
- Create: `apps/apple/Packages/LarkFMData/Sources/LarkFMData/Models/LarkFMStore.swift`
- Test: `apps/apple/Packages/LarkFMData/Tests/LarkFMDataTests/SchemaTests.swift`

**Interfaces:**
- Consumes: `LarkFMData` target 已存在。
- Produces: `Podcast`、`Episode`、`PlaybackRecord`、`Favorite`、`QueueItem`、`SchemaV1`、`LarkFMStore.container(inMemory:)`。

- [ ] **Step 1: 写失败的 Schema 测试**

`SchemaTests.swift`：

```swift
import Foundation
import SwiftData
import Testing
@testable import LarkFMData

@MainActor
@Suite("Schema")
struct SchemaTests {
    @Test func insertsAndFetchesModels() throws {
        let container = try LarkFMStore.container(inMemory: true)
        let context = container.mainContext

        let podcast = Podcast()
        podcast.feedURL = "https://example.com/feed.xml"
        podcast.title = "Example"
        context.insert(podcast)

        let episode = Episode()
        episode.guid = "ep-1"
        episode.title = "Episode 1"
        episode.podcast = podcast
        context.insert(episode)

        try context.save()

        #expect(try context.fetchCount(FetchDescriptor<Podcast>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<Episode>()) == 1)
    }

    @Test func deletingPodcastCascadesEpisodesAndUserState() throws {
        let container = try LarkFMStore.container(inMemory: true)
        let context = container.mainContext

        let podcast = Podcast()
        context.insert(podcast)

        let episode = Episode()
        episode.guid = "ep-1"
        episode.podcast = podcast
        context.insert(episode)

        let record = PlaybackRecord()
        record.episode = episode
        context.insert(record)

        let favorite = Favorite()
        favorite.episode = episode
        context.insert(favorite)

        let queueItem = QueueItem()
        queueItem.episode = episode
        context.insert(queueItem)

        try context.save()
        context.delete(podcast)
        try context.save()

        #expect(try context.fetchCount(FetchDescriptor<Episode>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<PlaybackRecord>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Favorite>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<QueueItem>()) == 0)
    }
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path apps/apple/Packages/LarkFMData`

Expected: 编译失败，提示 `cannot find 'LarkFMStore' in scope` 或模型类型不存在。

- [ ] **Step 3: 创建模型文件**

`Models/Podcast.swift`：

```swift
import Foundation
import SwiftData

@Model
public final class Podcast {
    public var id: UUID = UUID()
    public var feedURL: String = ""
    public var itunesID: Int?
    public var title: String = ""
    public var author: String = ""
    public var descriptionHTML: String = ""
    public var siteURL: String = ""
    public var language: String?
    public var copyright: String?
    public var ownerName: String?
    public var ownerEmail: String?
    public var artworkURL: String?
    public var categories: [String] = []
    public var keywords: [String] = []
    public var isExplicit: Bool = false
    public var searchText: String = ""
    public var isSubscribed: Bool = false
    public var subscribedAt: Date?
    public var lastRefreshedAt: Date?
    public var lastRefreshAttemptAt: Date?
    public var lastBuildDate: Date?
    public var refreshFailedCount: Int = 0
    public var httpETag: String?
    public var httpLastModified: String?

    @Relationship(deleteRule: .cascade, inverse: \Episode.podcast)
    public var episodes: [Episode]?

    public init() {}
}
```

`Models/Episode.swift`：

```swift
import Foundation
import SwiftData

@Model
public final class Episode {
    public var id: UUID = UUID()
    public var guid: String = ""
    public var itunesID: Int?
    public var title: String = ""
    public var descriptionHTML: String = ""
    public var audioURL: String = ""
    public var audioMimeType: String = "audio/mpeg"
    public var link: String = ""
    public var author: String?
    public var pubDate: Date?
    public var durationSeconds: Int?
    public var isExplicit: Bool = false
    public var artworkURL: String?
    public var searchText: String = ""
    public var isPlayed: Bool = false
    public var playProgressSeconds: Double = 0
    public var lastPlayedAt: Date?
    public var downloadStateRaw: String = "none"
    public var downloadedRelativePath: String?
    public var downloadProgress: Double = 0
    public var byteSize: Int64?

    public var podcast: Podcast?

    @Relationship(deleteRule: .cascade, inverse: \PlaybackRecord.episode)
    public var playbackRecord: PlaybackRecord?

    @Relationship(deleteRule: .cascade, inverse: \Favorite.episode)
    public var favorite: Favorite?

    @Relationship(deleteRule: .cascade, inverse: \QueueItem.episode)
    public var queueItem: QueueItem?

    public init() {}
}
```

`Models/PlaybackRecord.swift`：

```swift
import Foundation
import SwiftData

@Model
public final class PlaybackRecord {
    public var id: UUID = UUID()
    public var progressSeconds: Double = 0
    public var isCompleted: Bool = false
    public var lastPlayedAt: Date?
    public var episode: Episode?

    public init() {}
}
```

`Models/Favorite.swift`：

```swift
import Foundation
import SwiftData

@Model
public final class Favorite {
    public var id: UUID = UUID()
    public var createdAt: Date = Date()
    public var episode: Episode?

    public init() {}
}
```

`Models/QueueItem.swift`：

```swift
import Foundation
import SwiftData

@Model
public final class QueueItem {
    public var id: UUID = UUID()
    public var position: Double = 0
    public var addedAt: Date = Date()
    public var episode: Episode?

    public init() {}
}
```

- [ ] **Step 4: 创建 Schema 与容器**

`Models/Schema.swift`：

```swift
import SwiftData

public enum SchemaV1: VersionedSchema {
    public static var versionIdentifier: Schema.Version { .init(1, 0, 0) }

    public static var models: [any PersistentModel.Type] {
        [
            Podcast.self,
            Episode.self,
            PlaybackRecord.self,
            Favorite.self,
            QueueItem.self
        ]
    }
}

public enum LarkFMMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] {
        [SchemaV1.self]
    }

    public static var stages: [MigrationStage] {
        []
    }
}
```

`Models/LarkFMStore.swift`：

```swift
import Foundation
import SwiftData

public enum LarkFMStore {
    public static func container(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV1.self)
        let configuration = ModelConfiguration(
            "LarkFM",
            schema: schema,
            isStoredInMemoryOnly: inMemory
        )
        return try ModelContainer(
            for: schema,
            migrationPlan: LarkFMMigrationPlan.self,
            configurations: configuration
        )
    }
}
```

- [ ] **Step 5: 运行测试确认通过**

Run: `swift test --package-path apps/apple/Packages/LarkFMData`

Expected: `Test run with 2 tests passed` 或等价通过信息，退出码 0。

- [ ] **Step 6: 暂存改动**

```bash
git add apps/apple/Packages/LarkFMData
```

---

### Task 3: App target 接入 Swift 6、沙盒 entitlement 与本地包

**Files:**
- Create: `apps/apple/LarkFM/LarkFM.entitlements`
- Modify: `apps/apple/LarkFM/MyApp.swift`
- Modify: `apps/apple/LarkFM/ContentView.swift`
- Modify: `apps/apple/LarkFM.xcodeproj/project.pbxproj`

**Interfaces:**
- Consumes: `LarkFMStore.container()`、`RootView`。
- Produces: 可构建、可启动的 macOS app target；已链接三个本地包。

- [ ] **Step 1: 创建 entitlement 文件**

`apps/apple/LarkFM/LarkFM.entitlements`：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key>
    <true/>
    <key>com.apple.security.network.client</key>
    <true/>
</dict>
</plist>
```

- [ ] **Step 2: 用 xcode-project-setup skill 修改工程**

调用 `xcode-project-setup` skill，对 `apps/apple/LarkFM.xcodeproj` 执行以下修改：

- 为两个 build configuration 设置 `CODE_SIGN_ENTITLEMENTS = LarkFM/LarkFM.entitlements;`。
- 为两个 build configuration 设置 `SWIFT_VERSION = 6.0;`。
- 为两个 build configuration 设置 `SWIFT_STRICT_CONCURRENCY = complete;`。
- 添加三个本地包引用，相对路径分别为 `Packages/LarkFMKit`、`Packages/LarkFMData`、`Packages/LarkFMDesign`。
- 把三个产品 `LarkFMKit`、`LarkFMData`、`LarkFMDesign` 链接到 `LarkFM` app target 的 Frameworks 构建阶段。

- [ ] **Step 3: 替换 App 入口**

`apps/apple/LarkFM/MyApp.swift`：

```swift
import SwiftData
import SwiftUI
import LarkFMData

@main
struct LarkFMApp: App {
    private let container: ModelContainer

    init() {
        do {
            container = try LarkFMStore.container()
        } catch {
            fatalError("无法打开本地数据库: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .modelContainer(container)
        }

        #if os(macOS)
        Settings {
            SettingsPlaceholderView()
                .modelContainer(container)
        }
        #endif
    }
}
```

- [ ] **Step 4: 替换占位视图**

`apps/apple/LarkFM/ContentView.swift`：

```swift
import SwiftUI

struct RootView: View {
    var body: some View {
        NavigationSplitView {
            List {
                Label("订阅", systemImage: "dot.radiowaves.left.and.right")
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        } detail: {
            ContentUnavailableView(
                "尚未订阅",
                systemImage: "dot.radiowaves.left.and.right",
                description: Text("点击工具栏的加号添加一个 RSS 订阅。")
            )
        }
        .frame(minWidth: 900, minHeight: 560)
    }
}

struct SettingsPlaceholderView: View {
    var body: some View {
        Text("设置")
            .padding(20)
    }
}
```

- [ ] **Step 5: 构建 macOS app**

Run:

```bash
cd apps/apple
xcodebuild -scheme LarkFM -destination 'platform=macOS' build
```

Expected: 末行 `** BUILD SUCCEEDED **`，退出码 0。

- [ ] **Step 6: 暂存改动**

```bash
git add apps/apple/LarkFM apps/apple/LarkFM.xcodeproj/project.pbxproj
```

---

### Task 4: Feed DTO、基础 RSS 解析器与第一个契约夹具

**Files:**
- Create: `apps/apple/Packages/LarkFMKit/Sources/LarkFMKit/Feed/ParsedFeed.swift`
- Create: `apps/apple/Packages/LarkFMKit/Sources/LarkFMKit/Feed/FeedParseError.swift`
- Create: `apps/apple/Packages/LarkFMKit/Sources/LarkFMKit/Feed/FeedParser.swift`
- Create: `apps/apple/Packages/LarkFMKit/Tests/LarkFMKitTests/Support/FixtureLoader.swift`
- Create: `apps/apple/Packages/LarkFMKit/Tests/LarkFMKitTests/FeedParserTests.swift`
- Create: `packages/contracts/feeds/cases/rss-basic/input.xml`
- Create: `packages/contracts/feeds/cases/rss-basic/meta.json`

**Interfaces:**
- Consumes: `LarkFMKit` target。
- Produces: `ParsedFeed`、`ParsedEpisode`、`FeedParser.init(clock:)`、`FeedParser.parse(_:) throws -> ParsedFeed`、`FeedParseError`。

- [ ] **Step 1: 写基础解析测试与夹具**

`packages/contracts/feeds/cases/rss-basic/input.xml`：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0"
     xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"
     xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>Example Podcast</title>
    <link>https://example.com</link>
    <description>An example podcast.</description>
    <language>en</language>
    <copyright>2026 Example</copyright>
    <itunes:author>Example Author</itunes:author>
    <itunes:image href="https://example.com/cover.jpg"/>
    <itunes:category text="Technology"/>
    <itunes:category text="News"/>
    <itunes:keywords>swift, apple, swift</itunes:keywords>
    <itunes:explicit>no</itunes:explicit>
    <itunes:owner>
      <itunes:name>Owner</itunes:name>
      <itunes:email>owner@example.com</itunes:email>
    </itunes:owner>
    <lastBuildDate>Tue, 27 Oct 2026 10:00:00 GMT</lastBuildDate>
    <item>
      <title>Episode 1</title>
      <description>First episode</description>
      <link>https://example.com/1</link>
      <guid>ep-1</guid>
      <pubDate>Mon, 26 Oct 2026 09:00:00 GMT</pubDate>
      <enclosure url="https://example.com/ep1.mp3" type="audio/mpeg" length="1234"/>
      <itunes:duration>01:02:03</itunes:duration>
      <itunes:author>Example Author</itunes:author>
      <itunes:image href="https://example.com/ep1.jpg"/>
      <itunes:explicit>yes</itunes:explicit>
    </item>
    <item>
      <title>Episode 2</title>
      <description><![CDATA[Second <b>episode</b>]]></description>
      <guid>ep-2</guid>
      <pubDate>2026-10-25T08:00:00Z</pubDate>
      <enclosure url="https://example.com/ep2.mp3"/>
    </item>
  </channel>
</rss>
```

`packages/contracts/feeds/cases/rss-basic/meta.json`：

```json
{
  "description": "基础 RSS：channel 元数据、两个 item、CDATA 与 iTunes 命名空间",
  "now": "2026-10-29T12:00:00Z"
}
```

`FixtureLoader.swift`：

```swift
import Foundation
@testable import LarkFMKit

enum FixtureLoader {
    static var repoRoot: URL {
        var url = URL(fileURLWithPath: #filePath)
        while url.path != "/" {
            if FileManager.default.fileExists(
                atPath: url.appendingPathComponent("packages/contracts").path
            ) {
                return url
            }
            url.deleteLastPathComponent()
        }
        fatalError("未找到仓库根目录")
    }

    static var feedsRoot: URL {
        repoRoot.appendingPathComponent("packages/contracts/feeds/cases")
    }

    static func data(_ relativePath: String) throws -> Data {
        try Data(contentsOf: feedsRoot.appendingPathComponent(relativePath))
    }
}
```

`FeedParserTests.swift`：

```swift
import Foundation
import Testing
@testable import LarkFMKit

@Suite("FeedParser")
struct FeedParserTests {
    private let fixedNow = ISO8601DateFormatter().date(from: "2026-10-29T12:00:00Z")!

    @Test func parsesChannelAndItems() throws {
        let data = try FixtureLoader.data("rss-basic/input.xml")
        let feed = try FeedParser(clock: { self.fixedNow }).parse(data)

        #expect(feed.title == "Example Podcast")
        #expect(feed.episodes.count == 2)
        #expect(feed.episodes[0].guid == "ep-1")
        #expect(feed.episodes[0].audioURL == "https://example.com/ep1.mp3")
        #expect(feed.episodes[0].title == "Episode 1")
        #expect(feed.episodes[1].descriptionHTML == "Second <b>episode</b>")
    }
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path apps/apple/Packages/LarkFMKit`

Expected: 编译失败，提示 `cannot find 'FeedParser' in scope`。

- [ ] **Step 3: 创建 DTO 与错误类型**

`Feed/ParsedFeed.swift`：

```swift
import Foundation

public struct ParsedFeed: Codable, Sendable, Equatable {
    public var title: String
    public var author: String
    public var descriptionHTML: String
    public var artworkURL: String?
    public var siteURL: String
    public var language: String?
    public var copyright: String?
    public var categories: [String]
    public var keywords: [String]
    public var isExplicit: Bool
    public var ownerName: String?
    public var ownerEmail: String?
    public var lastBuildDate: Date?
    public var episodes: [ParsedEpisode]

    public init(
        title: String,
        author: String,
        descriptionHTML: String,
        artworkURL: String?,
        siteURL: String,
        language: String?,
        copyright: String?,
        categories: [String],
        keywords: [String],
        isExplicit: Bool,
        ownerName: String?,
        ownerEmail: String?,
        lastBuildDate: Date?,
        episodes: [ParsedEpisode]
    ) {
        self.title = title
        self.author = author
        self.descriptionHTML = descriptionHTML
        self.artworkURL = artworkURL
        self.siteURL = siteURL
        self.language = language
        self.copyright = copyright
        self.categories = categories
        self.keywords = keywords
        self.isExplicit = isExplicit
        self.ownerName = ownerName
        self.ownerEmail = ownerEmail
        self.lastBuildDate = lastBuildDate
        self.episodes = episodes
    }
}

public struct ParsedEpisode: Codable, Sendable, Equatable {
    public var guid: String
    public var itunesID: Int?
    public var title: String
    public var descriptionHTML: String
    public var link: String
    public var author: String?
    public var audioURL: String
    public var audioMimeType: String
    public var pubDate: Date?
    public var durationSeconds: Int?
    public var isExplicit: Bool
    public var artworkURL: String?

    public init(
        guid: String,
        itunesID: Int?,
        title: String,
        descriptionHTML: String,
        link: String,
        author: String?,
        audioURL: String,
        audioMimeType: String,
        pubDate: Date?,
        durationSeconds: Int?,
        isExplicit: Bool,
        artworkURL: String?
    ) {
        self.guid = guid
        self.itunesID = itunesID
        self.title = title
        self.descriptionHTML = descriptionHTML
        self.link = link
        self.author = author
        self.audioURL = audioURL
        self.audioMimeType = audioMimeType
        self.pubDate = pubDate
        self.durationSeconds = durationSeconds
        self.isExplicit = isExplicit
        self.artworkURL = artworkURL
    }
}
```

`Feed/FeedParseError.swift`：

```swift
import Foundation

public struct FeedParseError: Error, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case malformedXML
    }

    public let kind: Kind
    public let message: String

    public init(kind: Kind, message: String) {
        self.kind = kind
        self.message = message
    }
}
```

- [ ] **Step 4: 创建解析器骨架**

`Feed/FeedParser.swift`：

```swift
import Foundation

public struct FeedParser: Sendable {
    private let clock: @Sendable () -> Date

    public init(clock: @escaping @Sendable () -> Date = { Date() }) {
        self.clock = clock
    }

    public func parse(_ data: Data) throws -> ParsedFeed {
        let delegate = FeedXMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false

        guard parser.parse() else {
            throw FeedParseError(
                kind: .malformedXML,
                message: parser.parserError?.localizedDescription ?? "XML 解析失败"
            )
        }
        return delegate.makeFeed(clock: clock())
    }
}

private final class FeedXMLDelegate: NSObject, XMLParserDelegate {
    private struct RawChannel {
        var title = ""
        var link = ""
        var description = ""
        var language: String?
        var copyright: String?
        var itunesAuthor: String?
        var dcCreator: String?
        var itunesSummary: String?
        var itunesImageHref: String?
        var imageURL: String?
        var keywords: String?
        var explicit: String?
        var ownerName: String?
        var ownerEmail: String?
        var lastBuildDate: String?
        var categories: [String] = []
    }

    private struct RawItem {
        var title = ""
        var link = ""
        var description = ""
        var summary: String?
        var guid: String?
        var pubDate: String?
        var enclosureURL: String?
        var enclosureType: String?
        var duration: String?
        var explicit: String?
        var imageHref: String?
        var author: String?
        var itunesAuthor: String?
        var dcCreator: String?
        var itunesID: String?
    }

    private var channel = RawChannel()
    private var items: [RawItem] = []
    private var currentItem: RawItem?
    private var elementStack: [String] = []
    private var text = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        elementStack.append(elementName)
        text = ""

        if elementName == "item" {
            currentItem = RawItem()
        }

        if elementName == "itunes:image", let href = attributeDict["href"] {
            if currentItem != nil {
                currentItem?.imageHref = href
            } else {
                channel.itunesImageHref = href
            }
        }

        if elementName == "enclosure", var item = currentItem, item.enclosureURL == nil {
            item.enclosureURL = attributeDict["url"]
            item.enclosureType = attributeDict["type"]
            currentItem = item
        }

        if elementName == "itunes:category", let value = attributeDict["text"] {
            channel.categories.append(value)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) -> Int {
        if let value = String(data: CDATABlock, encoding: .utf8) {
            text += value
        }
        return CDATABlock.count
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parent = elementStack.dropLast().last

        switch elementName {
        case "title":
            if currentItem != nil {
                currentItem?.title = value
            } else if parent == "channel" {
                channel.title = value
            }
        case "link":
            if currentItem != nil {
                currentItem?.link = value
            } else if parent == "channel" {
                channel.link = value
            }
        case "description":
            if currentItem != nil {
                currentItem?.description = value
            } else if parent == "channel" {
                channel.description = value
            }
        case "itunes:summary":
            if currentItem != nil {
                currentItem?.summary = value
            } else {
                channel.itunesSummary = value
            }
        case "guid":
            if currentItem != nil, !value.isEmpty {
                currentItem?.guid = value
            }
        case "pubDate":
            if currentItem != nil {
                currentItem?.pubDate = value
            }
        case "itunes:duration":
            if currentItem != nil {
                currentItem?.duration = value
            }
        case "itunes:explicit":
            if currentItem != nil {
                currentItem?.explicit = value
            } else {
                channel.explicit = value
            }
        case "itunes:author":
            if currentItem != nil {
                currentItem?.itunesAuthor = value
            } else {
                channel.itunesAuthor = value
            }
        case "dc:creator":
            if currentItem != nil {
                currentItem?.dcCreator = value
            } else {
                channel.dcCreator = value
            }
        case "language":
            channel.language = value
        case "copyright":
            channel.copyright = value
        case "itunes:keywords":
            channel.keywords = value
        case "itunes:name":
            if parent == "itunes:owner" {
                channel.ownerName = value
            }
        case "itunes:email":
            if parent == "itunes:owner" {
                channel.ownerEmail = value
            }
        case "lastBuildDate":
            channel.lastBuildDate = value
        case "url":
            if currentItem == nil, elementStack.contains("image") {
                channel.imageURL = value
            }
        case "itunes:id":
            if currentItem != nil {
                currentItem?.itunesID = value
            }
        case "item":
            if let item = currentItem {
                items.append(item)
            }
            currentItem = nil
        default:
            break
        }

        elementStack.removeLast()
        text = ""
    }

    func makeFeed(clock: Date) -> ParsedFeed {
        let parsedItems = items.enumerated().map { index, raw in
            ParsedEpisode(
                guid: raw.guid ?? "auto_guid:index_\(index)",
                itunesID: raw.itunesID.flatMap(Int.init),
                title: raw.title,
                descriptionHTML: raw.description.isEmpty ? (raw.summary ?? "") : raw.description,
                link: raw.link,
                author: [raw.author, raw.itunesAuthor, raw.dcCreator]
                    .compactMap { $0 }
                    .first { !$0.isEmpty },
                audioURL: raw.enclosureURL ?? "",
                audioMimeType: raw.enclosureType ?? "audio/mpeg",
                pubDate: nil,
                durationSeconds: nil,
                isExplicit: parseBool(raw.explicit),
                artworkURL: raw.imageHref
            )
        }

        return ParsedFeed(
            title: channel.title,
            author: firstNonEmpty(channel.itunesAuthor, channel.dcCreator, channel.title),
            descriptionHTML: channel.description.isEmpty
                ? (channel.itunesSummary ?? "")
                : channel.description,
            artworkURL: channel.itunesImageHref ?? channel.imageURL,
            siteURL: channel.link,
            language: channel.language,
            copyright: channel.copyright,
            categories: unique(channel.categories),
            keywords: splitKeywords(channel.keywords),
            isExplicit: parseBool(channel.explicit),
            ownerName: channel.ownerName,
            ownerEmail: channel.ownerEmail,
            lastBuildDate: clock,
            episodes: parsedItems
        )
    }

    private func firstNonEmpty(_ values: String?...) -> String {
        values.compactMap { $0 }.first { !$0.isEmpty } ?? ""
    }

    private func parseBool(_ raw: String?) -> Bool {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        return value == "yes" || value == "true" || value == "1"
    }

    private func splitKeywords(_ raw: String?) -> [String] {
        guard let raw else { return [] }
        return unique(
            raw.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
    }

    private func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
```

- [ ] **Step 5: 运行测试确认通过**

Run: `swift test --package-path apps/apple/Packages/LarkFMKit`

Expected: 解析测试通过，退出码 0。

- [ ] **Step 6: 暂存改动**

```bash
git add apps/apple/Packages/LarkFMKit packages/contracts/feeds/cases/rss-basic
```

---

### Task 5: 日期、时长、GUID 归一化与边界夹具

**Files:**
- Create: `apps/apple/Packages/LarkFMKit/Sources/LarkFMKit/Feed/FeedDateParser.swift`
- Create: `apps/apple/Packages/LarkFMKit/Sources/LarkFMKit/Feed/DurationParser.swift`
- Create: `apps/apple/Packages/LarkFMKit/Sources/LarkFMKit/Feed/GUIDNormalizer.swift`
- Create: `apps/apple/Packages/LarkFMKit/Sources/LarkFMKit/Feed/FeedURL.swift`
- Modify: `apps/apple/Packages/LarkFMKit/Sources/LarkFMKit/Feed/FeedParser.swift`
- Modify: `apps/apple/Packages/LarkFMKit/Tests/LarkFMKitTests/FeedParserTests.swift`
- Create: `packages/contracts/feeds/cases/rss-basic/expected.json`
- Create: 其余边界夹具目录（见 Step 1）

**Interfaces:**
- Consumes: `ParsedFeed`、`ParsedEpisode`、`FeedParser`。
- Produces: `FeedDateParser.parse(_:)`、`DurationParser.parse(_:)`、`GUIDNormalizer.normalize(raw:enclosureURL:index:)`、`FeedURL.normalize(_:)`。

- [ ] **Step 1: 创建边界夹具**

Run:

```bash
cd packages/contracts/feeds/cases

for case in rss-missing-guid rss-duplicate-guid rss-itunes rss-dates rss-duration rss-cdata rss-empty-channel rss-malformed rss-utf16 rss-multi-enclosure; do
  mkdir -p "$case"
  printf '{"description":"%s","now":"2026-10-29T12:00:00Z"}\n' "$case" > "$case/meta.json"
done

cat > rss-missing-guid/input.xml <<'EOF'
<rss version="2.0"><channel><title>No GUID</title>
<item><title>A</title><enclosure url="https://example.com/a.mp3"/></item>
<item><title>B</title></item>
</channel></rss>
EOF

cat > rss-duplicate-guid/input.xml <<'EOF'
<rss version="2.0"><channel><title>Duplicates</title>
<item><title>First</title><guid>same</guid></item>
<item><title>Second</title><guid>same</guid></item>
</channel></rss>
EOF

cat > rss-itunes/input.xml <<'EOF'
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" xmlns:dc="http://purl.org/dc/elements/1.1/"><channel>
<title>iTunes Feed</title><itunes:summary>Summary only</itunes:summary>
<dc:creator>DC Author</dc:creator>
<image><url>https://example.com/channel.jpg</url></image>
<item><title>Item</title><guid>i-1</guid><itunes:summary>Item summary</itunes:summary>
<itunes:duration>1:02:03</itunes:duration><itunes:explicit>true</itunes:explicit>
<itunes:image href="https://example.com/item.jpg"/><enclosure url="https://example.com/i.mp3" type="audio/mp4"/>
</item></channel></rss>
EOF

cat > rss-dates/input.xml <<'EOF'
<rss version="2.0"><channel><title>Dates</title>
<item><title>A</title><guid>d-1</guid><pubDate>Mon, 26 Oct 2026 09:00:00 PST</pubDate></item>
<item><title>B</title><guid>d-2</guid><pubDate>2026-10-25T08:00:00Z</pubDate></item>
<item><title>C</title><guid>d-3</guid><pubDate>not a date</pubDate></item>
</channel></rss>
EOF

cat > rss-duration/input.xml <<'EOF'
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel><title>Durations</title>
<item><title>A</title><guid>t-1</guid><itunes:duration>01:02:03</itunes:duration></item>
<item><title>B</title><guid>t-2</guid><itunes:duration>45:00</itunes:duration></item>
<item><title>C</title><guid>t-3</guid><itunes:duration>123</itunes:duration></item>
<item><title>D</title><guid>t-4</guid><itunes:duration>bad</itunes:duration></item>
</channel></rss>
EOF

cat > rss-cdata/input.xml <<'EOF'
<rss version="2.0"><channel><title>CDATA</title>
<item><title>A</title><guid>c-1</guid><description><![CDATA[Hello <b>world</b>]]></description></item>
</channel></rss>
EOF

cat > rss-empty-channel/input.xml <<'EOF'
<rss version="2.0"><channel></channel></rss>
EOF

cat > rss-malformed/input.xml <<'EOF'
<rss version="2.0"><channel><title>Broken
EOF

cat > rss-utf16/input.xml <<'EOF'
<rss version="2.0"><channel><title>UTF16 Feed</title><item><title>A</title><guid>u-1</guid></item></channel></rss>
EOF

cat > rss-multi-enclosure/input.xml <<'EOF'
<rss version="2.0"><channel><title>Multi Enclosure</title>
<item><title>A</title><guid>m-1</guid>
<enclosure url="https://example.com/a.mp3" type="audio/mpeg"/>
<enclosure url="https://example.com/a.m4a" type="audio/mp4"/>
</item></channel></rss>
EOF

iconv -f UTF-8 -t UTF-16 rss-utf16/input.xml > rss-utf16/input.tmp
mv rss-utf16/input.tmp rss-utf16/input.xml
```

- [ ] **Step 2: 写失败测试**

在 `FeedParserTests` 中追加：

```swift
@Test func appliesFallbacksAndNormalization() throws {
    let feed = try FeedParser(clock: { self.fixedNow }).parse(
        FixtureLoader.data("rss-missing-guid/input.xml")
    )
    #expect(feed.episodes.map(\.guid) == [
        "auto_guid:https://example.com/a.mp3",
        "auto_guid:index_1"
    ])
}

@Test func keepsFirstDuplicateGUID() throws {
    let feed = try FeedParser(clock: { self.fixedNow }).parse(
        FixtureLoader.data("rss-duplicate-guid/input.xml")
    )
    #expect(feed.episodes.count == 1)
    #expect(feed.episodes[0].title == "First")
}

@Test func parsesITunesFields() throws {
    let feed = try FeedParser(clock: { self.fixedNow }).parse(
        FixtureLoader.data("rss-itunes/input.xml")
    )
    #expect(feed.descriptionHTML == "Summary only")
    #expect(feed.author == "DC Author")
    #expect(feed.artworkURL == "https://example.com/channel.jpg")
    #expect(feed.episodes[0].descriptionHTML == "Item summary")
    #expect(feed.episodes[0].durationSeconds == 3723)
    #expect(feed.episodes[0].isExplicit)
    #expect(feed.episodes[0].audioMimeType == "audio/mp4")
    #expect(feed.episodes[0].artworkURL == "https://example.com/item.jpg")
}

@Test func parsesDatesAndFallsBackToFetchTime() throws {
    let feed = try FeedParser(clock: { self.fixedNow }).parse(
        FixtureLoader.data("rss-dates/input.xml")
    )
    #expect(feed.episodes[0].pubDate == ISO8601DateFormatter().date(from: "2026-10-26T17:00:00Z")!)
    #expect(feed.episodes[1].pubDate == ISO8601DateFormatter().date(from: "2026-10-25T08:00:00Z")!)
    #expect(feed.episodes[2].pubDate == self.fixedNow)
}

@Test func parsesDurationVariants() throws {
    let feed = try FeedParser(clock: { self.fixedNow }).parse(
        FixtureLoader.data("rss-duration/input.xml")
    )
    #expect(feed.episodes[0].durationSeconds == 3723)
    #expect(feed.episodes[1].durationSeconds == 2700)
    #expect(feed.episodes[2].durationSeconds == 123)
    #expect(feed.episodes[3].durationSeconds == nil)
}

@Test func parsesCDATAAndEmptyChannel() throws {
    let cdata = try FeedParser(clock: { self.fixedNow }).parse(
        FixtureLoader.data("rss-cdata/input.xml")
    )
    #expect(cdata.episodes[0].descriptionHTML == "Hello <b>world</b>")

    let empty = try FeedParser(clock: { self.fixedNow }).parse(
        FixtureLoader.data("rss-empty-channel/input.xml")
    )
    #expect(empty.title.isEmpty)
    #expect(empty.episodes.isEmpty)
    #expect(empty.lastBuildDate == self.fixedNow)
}

@Test func rejectsMalformedXML() {
    #expect(throws: FeedParseError.self) {
        try FeedParser(clock: { self.fixedNow }).parse(
            FixtureLoader.data("rss-malformed/input.xml")
        )
    }
}

@Test func parsesUTF16() throws {
    let feed = try FeedParser(clock: { self.fixedNow }).parse(
        FixtureLoader.data("rss-utf16/input.xml")
    )
    #expect(feed.title == "UTF16 Feed")
}

@Test func usesFirstEnclosure() throws {
    let feed = try FeedParser(clock: { self.fixedNow }).parse(
        FixtureLoader.data("rss-multi-enclosure/input.xml")
    )
    #expect(feed.episodes[0].audioURL == "https://example.com/a.mp3")
    #expect(feed.episodes[0].audioMimeType == "audio/mpeg")
}

@Test func normalizesFeedURLs() {
    #expect(FeedURL.normalize("Example.COM/feed.xml")?.absoluteString == "https://example.com/feed.xml")
    #expect(FeedURL.normalize("https://example.com/feed.xml#fragment")?.absoluteString == "https://example.com/feed.xml")
    #expect(FeedURL.normalize("ftp://example.com/feed") == nil)
    #expect(FeedURL.normalize("   ") == nil)
}
```

- [ ] **Step 3: 运行测试确认失败**

Run: `swift test --package-path apps/apple/Packages/LarkFMKit`

Expected: 断言失败或编译失败，至少覆盖日期、时长、GUID 归一化中的一项。

- [ ] **Step 4: 实现日期、时长、GUID 与 URL 工具**

`Feed/FeedDateParser.swift`：

```swift
import Foundation

public enum FeedDateParser {
    private static let knownOffsets: [String: String] = [
        "EST": "-0500", "EDT": "-0400",
        "CST": "-0600", "CDT": "-0500",
        "MST": "-0700", "MDT": "-0600",
        "PST": "-0800", "PDT": "-0700"
    ]

    public static func parse(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: value) {
            return date
        }

        let normalized = replacingTimeZoneAbbreviation(in: value)
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm Z",
            "dd MMM yyyy HH:mm:ss Z",
            "dd MMM yyyy HH:mm Z"
        ]

        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            if let date = formatter.date(from: normalized) {
                return date
            }
        }
        return nil
    }

    private static func replacingTimeZoneAbbreviation(in value: String) -> String {
        let parts = value.split(separator: " ")
        guard let last = parts.last,
              last.count >= 2,
              last.allSatisfy({ $0.isLetter }) else {
            return value
        }

        let token = String(last).uppercased()
        if token == "GMT" || token == "UTC" {
            return parts.dropLast().joined(separator: " ") + " +0000"
        }
        let offset = knownOffsets[token] ?? "+0000"
        return parts.dropLast().joined(separator: " ") + " " + offset
    }
}
```

`Feed/DurationParser.swift`：

```swift
import Foundation

public enum DurationParser {
    public static func parse(_ raw: String?) -> Int? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        let parts = value.split(separator: ":").map(String.init)
        guard (1...3).contains(parts.count) else { return nil }

        var total = 0
        for part in parts {
            guard let component = Int(part), component >= 0 else { return nil }
            total = total * 60 + component
        }
        return total
    }
}
```

`Feed/GUIDNormalizer.swift`：

```swift
import Foundation

public enum GUIDNormalizer {
    public static func normalize(raw: String?, enclosureURL: String?, index: Int) -> String {
        if let raw {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                return value
            }
        }
        if let enclosureURL {
            let value = enclosureURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                return "auto_guid:\(value)"
            }
        }
        return "auto_guid:index_\(index)"
    }
}
```

`Feed/FeedURL.swift`：

```swift
import Foundation

public enum FeedURL {
    public static func normalize(_ raw: String) -> URL? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if !value.contains("://") {
            value = "https://" + value
        }
        guard var components = URLComponents(string: value) else { return nil }
        guard let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        components.scheme = scheme
        components.host = components.host?.lowercased()
        components.fragment = nil
        return components.url
    }
}
```

- [ ] **Step 5: 更新解析器使用工具**

把 `makeFeed(clock:)` 替换为：

```swift
func makeFeed(clock: Date) -> ParsedFeed {
    var seen = Set<String>()
    var parsedItems: [ParsedEpisode] = []

    for (index, raw) in items.enumerated() {
        let guid = GUIDNormalizer.normalize(
            raw: raw.guid,
            enclosureURL: raw.enclosureURL,
            index: index
        )
        guard seen.insert(guid).inserted else { continue }

        let description = raw.description.isEmpty ? (raw.summary ?? "") : raw.description
        let author = firstNonEmpty(raw.author, raw.itunesAuthor, raw.dcCreator)

        parsedItems.append(
            ParsedEpisode(
                guid: guid,
                itunesID: raw.itunesID.flatMap(Int.init),
                title: raw.title,
                descriptionHTML: description,
                link: raw.link,
                author: author.isEmpty ? nil : author,
                audioURL: raw.enclosureURL ?? "",
                audioMimeType: raw.enclosureType ?? "audio/mpeg",
                pubDate: FeedDateParser.parse(raw.pubDate) ?? clock,
                durationSeconds: DurationParser.parse(raw.duration),
                isExplicit: parseBool(raw.explicit),
                artworkURL: raw.imageHref
            )
        )
    }

    return ParsedFeed(
        title: channel.title,
        author: firstNonEmpty(channel.itunesAuthor, channel.dcCreator, channel.title),
        descriptionHTML: channel.description.isEmpty
            ? (channel.itunesSummary ?? "")
            : channel.description,
        artworkURL: channel.itunesImageHref ?? channel.imageURL,
        siteURL: channel.link,
        language: channel.language,
        copyright: channel.copyright,
        categories: unique(channel.categories),
        keywords: splitKeywords(channel.keywords),
        isExplicit: parseBool(channel.explicit),
        ownerName: channel.ownerName,
        ownerEmail: channel.ownerEmail,
        lastBuildDate: FeedDateParser.parse(channel.lastBuildDate) ?? clock,
        episodes: parsedItems
    )
}
```

- [ ] **Step 6: 创建 `rss-basic/expected.json` 并加完整比对测试**

`packages/contracts/feeds/cases/rss-basic/expected.json`：

```json
{
  "title": "Example Podcast",
  "author": "Example Author",
  "descriptionHTML": "An example podcast.",
  "artworkURL": "https://example.com/cover.jpg",
  "siteURL": "https://example.com",
  "language": "en",
  "copyright": "2026 Example",
  "categories": ["Technology", "News"],
  "keywords": ["swift", "apple"],
  "isExplicit": false,
  "ownerName": "Owner",
  "ownerEmail": "owner@example.com",
  "lastBuildDate": "2026-10-27T10:00:00Z",
  "episodes": [
    {
      "guid": "ep-1",
      "itunesID": null,
      "title": "Episode 1",
      "descriptionHTML": "First episode",
      "link": "https://example.com/1",
      "author": "Example Author",
      "audioURL": "https://example.com/ep1.mp3",
      "audioMimeType": "audio/mpeg",
      "pubDate": "2026-10-26T09:00:00Z",
      "durationSeconds": 3723,
      "isExplicit": true,
      "artworkURL": "https://example.com/ep1.jpg"
    },
    {
      "guid": "ep-2",
      "itunesID": null,
      "title": "Episode 2",
      "descriptionHTML": "Second <b>episode</b>",
      "link": "",
      "author": null,
      "audioURL": "https://example.com/ep2.mp3",
      "audioMimeType": "audio/mpeg",
      "pubDate": "2026-10-25T08:00:00Z",
      "durationSeconds": null,
      "isExplicit": false,
      "artworkURL": null
    }
  ]
}
```

在 `FixtureLoader` 中追加：

```swift
static func expectedFeed(_ relativePath: String) throws -> ParsedFeed {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(ParsedFeed.self, from: data(relativePath))
}
```

在 `FeedParserTests` 中追加：

```swift
@Test func matchesFullContractFixture() throws {
    let feed = try FeedParser(clock: { self.fixedNow }).parse(
        FixtureLoader.data("rss-basic/input.xml")
    )
    let expected = try FixtureLoader.expectedFeed("rss-basic/expected.json")
    #expect(feed == expected)
}
```

- [ ] **Step 7: 运行全部解析测试**

Run: `swift test --package-path apps/apple/Packages/LarkFMKit`

Expected: 全部通过，退出码 0。

- [ ] **Step 8: 暂存改动**

```bash
git add apps/apple/Packages/LarkFMKit packages/contracts/feeds/cases
```

---

### Task 6: FeedFetcher 条件请求与 URLProtocol 测试

**Files:**
- Create: `apps/apple/Packages/LarkFMData/Sources/LarkFMData/Feed/FeedFetcher.swift`
- Test: `apps/apple/Packages/LarkFMData/Tests/LarkFMDataTests/FeedFetcherTests.swift`

**Interfaces:**
- Consumes: `LarkFMData` target。
- Produces: `FeedFetchResponse`、`FeedFetching`、`FeedFetcher.fetch(url:etag:lastModified:) async throws -> FeedFetchResponse`、`FeedFetchError`。

- [ ] **Step 1: 写失败的抓取测试**

`FeedFetcherTests.swift`：

```swift
import Foundation
import Testing
@testable import LarkFMData

final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

@Suite("FeedFetcher", .serialized)
struct FeedFetcherTests {
    private let url = URL(string: "https://example.com/feed.xml")!

    @Test func sendsConditionalHeadersAndHandles304() async throws {
        StubURLProtocol.handler = { request in
            #expect(request.value(forHTTPHeaderField: "If-None-Match") == "\"abc\"")
            #expect(request.value(forHTTPHeaderField: "If-Modified-Since") == "Tue, 27 Oct 2026 10:00:00 GMT")
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 304,
                httpVersion: nil,
                headerFields: ["ETag": "\"abc\""]
            )!
            return (response, Data())
        }

        let fetcher = FeedFetcher(session: StubURLProtocol.makeSession())
        let result = try await fetcher.fetch(
            url: url,
            etag: "\"abc\"",
            lastModified: "Tue, 27 Oct 2026 10:00:00 GMT"
        )

        #expect(result.notModified)
        #expect(result.data.isEmpty)
    }

    @Test func returnsBodyAndCacheHeaders() async throws {
        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["ETag": "\"v1\"", "Last-Modified": "Mon, 26 Oct 2026 09:00:00 GMT"]
            )!
            return (response, Data("<rss/>".utf8))
        }

        let fetcher = FeedFetcher(session: StubURLProtocol.makeSession())
        let result = try await fetcher.fetch(url: url, etag: nil, lastModified: nil)

        #expect(!result.notModified)
        #expect(result.data == Data("<rss/>".utf8))
        #expect(result.etag == "\"v1\"")
        #expect(result.lastModified == "Mon, 26 Oct 2026 09:00:00 GMT")
    }

    @Test func throwsOnHTTPError() async {
        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!
            return (response, Data())
        }

        let fetcher = FeedFetcher(session: StubURLProtocol.makeSession())
        await #expect(throws: FeedFetchError.httpStatus(500)) {
            try await fetcher.fetch(url: url, etag: nil, lastModified: nil)
        }
    }
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path apps/apple/Packages/LarkFMData`

Expected: 编译失败，提示 `cannot find 'FeedFetcher' in scope`。

- [ ] **Step 3: 实现 FeedFetcher**

`Feed/FeedFetcher.swift`：

```swift
import Foundation

public struct FeedFetchResponse: Sendable, Equatable {
    public let data: Data
    public let etag: String?
    public let lastModified: String?
    public let notModified: Bool

    public init(data: Data, etag: String?, lastModified: String?, notModified: Bool) {
        self.data = data
        self.etag = etag
        self.lastModified = lastModified
        self.notModified = notModified
    }
}

public enum FeedFetchError: Error, Equatable, Sendable {
    case invalidResponse
    case httpStatus(Int)
}

public protocol FeedFetching: Sendable {
    func fetch(url: URL, etag: String?, lastModified: String?) async throws -> FeedFetchResponse
}

public struct FeedFetcher: FeedFetching {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetch(url: URL, etag: String?, lastModified: String?) async throws -> FeedFetchResponse {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("LarkFM/0.1 (macOS)", forHTTPHeaderField: "User-Agent")
        if let etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        if let lastModified {
            request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw FeedFetchError.invalidResponse
        }

        let responseETag = http.value(forHTTPHeaderField: "ETag")
        let responseLastModified = http.value(forHTTPHeaderField: "Last-Modified")

        if http.statusCode == 304 {
            return FeedFetchResponse(
                data: Data(),
                etag: responseETag ?? etag,
                lastModified: responseLastModified ?? lastModified,
                notModified: true
            )
        }

        guard (200..<300).contains(http.statusCode) else {
            throw FeedFetchError.httpStatus(http.statusCode)
        }

        return FeedFetchResponse(
            data: data,
            etag: responseETag,
            lastModified: responseLastModified,
            notModified: false
        )
    }
}
```

- [ ] **Step 4: 运行测试确认通过**

Run: `swift test --package-path apps/apple/Packages/LarkFMData`

Expected: `FeedFetcher` 三个测试全部通过，退出码 0。

- [ ] **Step 5: 暂存改动**

```bash
git add apps/apple/Packages/LarkFMData
```

---

### Task 7: FeedRepository 入库、去重与本地字段保护

**Files:**
- Create: `apps/apple/Packages/LarkFMData/Sources/LarkFMData/Feed/FeedRepository.swift`
- Test: `apps/apple/Packages/LarkFMData/Tests/LarkFMDataTests/FeedRepositoryTests.swift`

**Interfaces:**
- Consumes: `ParsedFeed`、`Podcast`、`Episode`、`ModelContext`。
- Produces: `FeedRepository.init(context:)`、`upsert(_:feedURL:fetchedAt:etag:lastModified:)`、`setSubscribed(_:podcast:at:)`、`delete(_:)`。

- [ ] **Step 1: 写失败的入库测试**

`FeedRepositoryTests.swift`：

```swift
import Foundation
import SwiftData
import Testing
import LarkFMKit
@testable import LarkFMData

@MainActor
@Suite("FeedRepository")
struct FeedRepositoryTests {
    private let fixedNow = ISO8601DateFormatter().date(from: "2026-10-29T12:00:00Z")!

    private func makeFeed(title: String = "Example", episodeTitle: String = "Episode 1") -> ParsedFeed {
        ParsedFeed(
            title: title,
            author: "Author",
            descriptionHTML: "Description",
            artworkURL: "https://example.com/cover.jpg",
            siteURL: "https://example.com",
            language: "en",
            copyright: nil,
            categories: ["Technology"],
            keywords: ["swift"],
            isExplicit: false,
            ownerName: nil,
            ownerEmail: nil,
            lastBuildDate: fixedNow,
            episodes: [
                ParsedEpisode(
                    guid: "ep-1",
                    itunesID: nil,
                    title: episodeTitle,
                    descriptionHTML: "Episode description",
                    link: "",
                    author: "Author",
                    audioURL: "https://example.com/ep1.mp3",
                    audioMimeType: "audio/mpeg",
                    pubDate: fixedNow,
                    durationSeconds: 60,
                    isExplicit: false,
                    artworkURL: nil
                )
            ]
        )
    }

    @Test func upsertIsIdempotentAndUpdatesCatalogFields() throws {
        let container = try LarkFMStore.container(inMemory: true)
        let context = container.mainContext
        let repository = FeedRepository(context: context)

        let first = try repository.upsert(
            makeFeed(title: "First"),
            feedURL: "https://example.com/feed.xml",
            fetchedAt: fixedNow
        )
        let second = try repository.upsert(
            makeFeed(title: "Second", episodeTitle: "Episode 1 Updated"),
            feedURL: "https://example.com/feed.xml",
            fetchedAt: fixedNow.addingTimeInterval(60)
        )

        #expect(first.id == second.id)
        #expect(try context.fetchCount(FetchDescriptor<Podcast>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<Episode>()) == 1)
        #expect(second.title == "Second")
        #expect(second.episodes?.first?.title == "Episode 1 Updated")
        #expect(second.isSubscribed)
    }

    @Test func refreshPreservesLocalPlaybackAndDownloadFields() throws {
        let container = try LarkFMStore.container(inMemory: true)
        let context = container.mainContext
        let repository = FeedRepository(context: context)

        let podcast = try repository.upsert(
            makeFeed(),
            feedURL: "https://example.com/feed.xml",
            fetchedAt: fixedNow
        )
        let episode = try #require(podcast.episodes?.first)
        episode.playProgressSeconds = 42
        episode.isPlayed = true
        episode.downloadStateRaw = "completed"
        episode.downloadedRelativePath = "audio/test.mp3"
        try context.save()

        _ = try repository.upsert(
            makeFeed(episodeTitle: "Episode 1 Updated"),
            feedURL: "https://example.com/feed.xml",
            fetchedAt: fixedNow.addingTimeInterval(60)
        )

        let refreshed = try #require(podcast.episodes?.first)
        #expect(refreshed.playProgressSeconds == 42)
        #expect(refreshed.isPlayed)
        #expect(refreshed.downloadStateRaw == "completed")
        #expect(refreshed.downloadedRelativePath == "audio/test.mp3")
        #expect(refreshed.title == "Episode 1 Updated")
    }

    @Test func unsubscribeKeepsEpisodes() throws {
        let container = try LarkFMStore.container(inMemory: true)
        let context = container.mainContext
        let repository = FeedRepository(context: context)

        let podcast = try repository.upsert(
            makeFeed(),
            feedURL: "https://example.com/feed.xml",
            fetchedAt: fixedNow
        )
        try repository.setSubscribed(false, podcast: podcast, at: fixedNow)

        #expect(!podcast.isSubscribed)
        #expect(try context.fetchCount(FetchDescriptor<Episode>()) == 1)
    }
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `swift test --package-path apps/apple/Packages/LarkFMData`

Expected: 编译失败，提示 `cannot find 'FeedRepository' in scope`。

- [ ] **Step 3: 实现 FeedRepository**

`Feed/FeedRepository.swift`：

```swift
import Foundation
import SwiftData
import LarkFMKit

@MainActor
public final class FeedRepository {
    private let context: ModelContext

    public init(context: ModelContext) {
        self.context = context
    }

    @discardableResult
    public func upsert(
        _ parsed: ParsedFeed,
        feedURL: String,
        fetchedAt: Date,
        etag: String? = nil,
        lastModified: String? = nil
    ) throws -> Podcast {
        let descriptor = FetchDescriptor<Podcast>(
            predicate: #Predicate { $0.feedURL == feedURL }
        )

        let podcast: Podcast
        if let existing = try context.fetch(descriptor).first {
            podcast = existing
        } else {
            podcast = Podcast()
            podcast.feedURL = feedURL
            podcast.isSubscribed = true
            podcast.subscribedAt = fetchedAt
            context.insert(podcast)
        }

        podcast.title = parsed.title
        podcast.author = parsed.author
        podcast.descriptionHTML = parsed.descriptionHTML
        podcast.artworkURL = parsed.artworkURL
        podcast.siteURL = parsed.siteURL
        podcast.language = parsed.language
        podcast.copyright = parsed.copyright
        podcast.categories = parsed.categories
        podcast.keywords = parsed.keywords
        podcast.isExplicit = parsed.isExplicit
        podcast.ownerName = parsed.ownerName
        podcast.ownerEmail = parsed.ownerEmail
        podcast.lastBuildDate = parsed.lastBuildDate
        podcast.searchText = searchText(
            [parsed.title, parsed.author, parsed.descriptionHTML] + parsed.keywords + parsed.categories
        )
        podcast.lastRefreshedAt = fetchedAt
        podcast.lastRefreshAttemptAt = fetchedAt
        podcast.refreshFailedCount = 0
        if let etag {
            podcast.httpETag = etag
        }
        if let lastModified {
            podcast.httpLastModified = lastModified
        }

        var episodesByGUID: [String: Episode] = [:]
        for episode in podcast.episodes ?? [] where !episode.guid.isEmpty {
            if episodesByGUID[episode.guid] == nil {
                episodesByGUID[episode.guid] = episode
            }
        }

        for parsedEpisode in parsed.episodes {
            let episode: Episode
            if let existing = episodesByGUID[parsedEpisode.guid] {
                episode = existing
            } else {
                episode = Episode()
                episode.guid = parsedEpisode.guid
                episode.podcast = podcast
                context.insert(episode)
                episodesByGUID[parsedEpisode.guid] = episode
            }

            episode.itunesID = parsedEpisode.itunesID
            episode.title = parsedEpisode.title
            episode.descriptionHTML = parsedEpisode.descriptionHTML
            episode.audioURL = parsedEpisode.audioURL
            episode.audioMimeType = parsedEpisode.audioMimeType
            episode.link = parsedEpisode.link
            episode.author = parsedEpisode.author
            episode.pubDate = parsedEpisode.pubDate
            episode.durationSeconds = parsedEpisode.durationSeconds
            episode.isExplicit = parsedEpisode.isExplicit
            episode.artworkURL = parsedEpisode.artworkURL
            episode.searchText = searchText(
                [parsedEpisode.title, parsedEpisode.author ?? "", parsedEpisode.descriptionHTML]
            )
        }

        try context.save()
        return podcast
    }

    public func setSubscribed(_ subscribed: Bool, podcast: Podcast, at date: Date) throws {
        podcast.isSubscribed = subscribed
        podcast.subscribedAt = subscribed ? date : nil
        try context.save()
    }

    public func delete(_ podcast: Podcast) throws {
        context.delete(podcast)
        try context.save()
    }

    private func searchText(_ values: [String]) -> String {
        values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .lowercased()
    }
}
```

- [ ] **Step 4: 运行测试确认通过**

Run: `swift test --package-path apps/apple/Packages/LarkFMData`

Expected: 仓库测试全部通过，退出码 0。

- [ ] **Step 5: 暂存改动**

```bash
git add apps/apple/Packages/LarkFMData
```

---

### Task 8: 刷新协调器、退避与结果应用

**Files:**
- Create: `apps/apple/Packages/LarkFMKit/Sources/LarkFMKit/Feed/FeedRefresh.swift`
- Create: `apps/apple/Packages/LarkFMData/Sources/LarkFMData/Feed/FeedRefreshCoordinator.swift`
- Create: `apps/apple/Packages/LarkFMData/Sources/LarkFMData/Feed/FeedRefreshApplier.swift`
- Test: `apps/apple/Packages/LarkFMKit/Tests/LarkFMKitTests/FeedRefreshTests.swift`
- Test: `apps/apple/Packages/LarkFMData/Tests/LarkFMDataTests/FeedRefreshCoordinatorTests.swift`

**Interfaces:**
- Consumes: `FeedFetching`、`FeedParser`、`FeedRepository`、`Podcast`。
- Produces: `FeedRefreshTarget`、`FeedRefreshOutcome`、`RefreshBackoff`、`FeedRefreshCoordinator.refresh(targets:now:)`、`FeedRefreshApplier.apply(_:at:)`。

- [ ] **Step 1: 写退避测试**

`FeedRefreshTests.swift`：

```swift
import Foundation
import Testing
@testable import LarkFMKit

@Suite("RefreshBackoff")
struct FeedRefreshTests {
    @Test func delayDoublesAndCapsAtOneDay() {
        #expect(RefreshBackoff.delay(failedCount: 1) == 120)
        #expect(RefreshBackoff.delay(failedCount: 2) == 240)
        #expect(RefreshBackoff.delay(failedCount: 20) == 86_400)
    }

    @Test func skipsOnlyInsideWindow() {
        let now = ISO8601DateFormatter().date(from: "2026-10-29T12:00:00Z")!
        #expect(RefreshBackoff.shouldSkip(failedCount: 0, lastAttempt: now, now: now) == false)
        #expect(RefreshBackoff.shouldSkip(failedCount: 2, lastAttempt: now.addingTimeInterval(-60), now: now))
        #expect(RefreshBackoff.shouldSkip(failedCount: 2, lastAttempt: now.addingTimeInterval(-300), now: now) == false)
        #expect(RefreshBackoff.shouldSkip(failedCount: 2, lastAttempt: nil, now: now) == false)
    }
}
```

- [ ] **Step 2: 写协调器与应用器测试**

`FeedRefreshCoordinatorTests.swift`：

```swift
import Foundation
import SwiftData
import Testing
import LarkFMKit
@testable import LarkFMData

private struct MockFetcher: FeedFetching {
    let result: @Sendable (URL) async throws -> FeedFetchResponse

    func fetch(url: URL, etag: String?, lastModified: String?) async throws -> FeedFetchResponse {
        try await result(url)
    }
}

@MainActor
@Suite("FeedRefresh")
struct FeedRefreshCoordinatorTests {
    private let now = ISO8601DateFormatter().date(from: "2026-10-29T12:00:00Z")!
    private let feedURL = "https://example.com/feed.xml"

    private func target(
        failedCount: Int = 0,
        lastAttempt: Date? = nil
    ) -> FeedRefreshTarget {
        FeedRefreshTarget(
            podcastID: UUID(),
            feedURL: feedURL,
            etag: nil,
            lastModified: nil,
            failedCount: failedCount,
            lastRefreshAttemptAt: lastAttempt
        )
    }

    private func feed() -> ParsedFeed {
        ParsedFeed(
            title: "Refreshed",
            author: "Author",
            descriptionHTML: "",
            artworkURL: nil,
            siteURL: "",
            language: nil,
            copyright: nil,
            categories: [],
            keywords: [],
            isExplicit: false,
            ownerName: nil,
            ownerEmail: nil,
            lastBuildDate: now,
            episodes: []
        )
    }

    @Test func skipsTargetInsideBackoffWindow() async {
        let fetcher = MockFetcher { _ in
            Issue.record("退避窗口内不应发起请求")
            return FeedFetchResponse(data: Data(), etag: nil, lastModified: nil, notModified: true)
        }
        let coordinator = FeedRefreshCoordinator(fetcher: fetcher)
        let result = await coordinator.refresh(
            targets: [target(failedCount: 2, lastAttempt: now.addingTimeInterval(-60))],
            now: now
        )

        guard case .some(.skipped) = result.first else {
            Issue.record("期望 skipped，实际为 \(String(describing: result.first))")
            return
        }
    }

    @Test func returnsUpdatedFeed() async {
        let payload = Data(
            "<rss version=\"2.0\"><channel><title>Refreshed</title></channel></rss>".utf8
        )
        let fetcher = MockFetcher { _ in
            FeedFetchResponse(data: payload, etag: "\"v2\"", lastModified: nil, notModified: false)
        }
        let coordinator = FeedRefreshCoordinator(fetcher: fetcher)
        let target = target()
        let result = await coordinator.refresh(targets: [target], now: now)

        guard case let .some(.updated(id, parsed, etag, _)) = result.first else {
            Issue.record("期望 updated，实际为 \(String(describing: result.first))")
            return
        }
        #expect(id == target.podcastID)
        #expect(parsed.title == "Refreshed")
        #expect(etag == "\"v2\"")
    }

    @Test func appliesFailuresAndSuccesses() throws {
        let container = try LarkFMStore.container(inMemory: true)
        let context = container.mainContext
        let repository = FeedRepository(context: context)
        let podcast = try repository.upsert(
            feed(),
            feedURL: feedURL,
            fetchedAt: now.addingTimeInterval(-600)
        )

        let applier = FeedRefreshApplier(context: context)
        try applier.apply(
            [.failed(podcastID: podcast.id, message: "timeout")],
            at: now
        )

        #expect(podcast.refreshFailedCount == 1)
        #expect(podcast.lastRefreshAttemptAt == now)

        try applier.apply(
            [.updated(podcastID: podcast.id, feed: feed(), etag: "\"v3\"", lastModified: nil)],
            at: now.addingTimeInterval(60)
        )

        #expect(podcast.refreshFailedCount == 0)
        #expect(podcast.httpETag == "\"v3\"")
        #expect(podcast.lastRefreshedAt == now.addingTimeInterval(60))
    }
}
```

- [ ] **Step 3: 运行测试确认失败**

Run:

```bash
swift test --package-path apps/apple/Packages/LarkFMKit
swift test --package-path apps/apple/Packages/LarkFMData
```

Expected: 编译失败，提示 `RefreshBackoff`、`FeedRefreshCoordinator`、`FeedRefreshApplier` 或 `FeedRefreshTarget` 不存在。

- [ ] **Step 4: 实现 Kit 侧类型与退避**

`Feed/FeedRefresh.swift`：

```swift
import Foundation

public struct FeedRefreshTarget: Sendable, Equatable {
    public let podcastID: UUID
    public let feedURL: String
    public let etag: String?
    public let lastModified: String?
    public let failedCount: Int
    public let lastRefreshAttemptAt: Date?

    public init(
        podcastID: UUID,
        feedURL: String,
        etag: String?,
        lastModified: String?,
        failedCount: Int,
        lastRefreshAttemptAt: Date?
    ) {
        self.podcastID = podcastID
        self.feedURL = feedURL
        self.etag = etag
        self.lastModified = lastModified
        self.failedCount = failedCount
        self.lastRefreshAttemptAt = lastRefreshAttemptAt
    }
}

public enum FeedRefreshOutcome: Sendable, Equatable {
    case skipped(podcastID: UUID)
    case notModified(podcastID: UUID, etag: String?, lastModified: String?)
    case updated(podcastID: UUID, feed: ParsedFeed, etag: String?, lastModified: String?)
    case failed(podcastID: UUID, message: String)
}

public enum RefreshBackoff {
    public static let maximumDelay: TimeInterval = 24 * 60 * 60

    public static func delay(failedCount: Int) -> TimeInterval {
        guard failedCount > 0 else { return 0 }
        return min(pow(2.0, Double(failedCount)) * 60, maximumDelay)
    }

    public static func shouldSkip(failedCount: Int, lastAttempt: Date?, now: Date) -> Bool {
        guard failedCount > 0, let lastAttempt else { return false }
        return now.timeIntervalSince(lastAttempt) < delay(failedCount: failedCount)
    }
}
```

- [ ] **Step 5: 实现协调器**

`Feed/FeedRefreshCoordinator.swift`：

```swift
import Foundation
import LarkFMKit

public actor FeedRefreshCoordinator {
    private let fetcher: any FeedFetching
    private let parser: FeedParser
    private let maxConcurrent: Int

    public init(
        fetcher: any FeedFetching,
        parser: FeedParser = FeedParser(),
        maxConcurrent: Int = 2
    ) {
        self.fetcher = fetcher
        self.parser = parser
        self.maxConcurrent = maxConcurrent
    }

    public func refresh(targets: [FeedRefreshTarget], now: Date = Date()) async -> [FeedRefreshOutcome] {
        var outcomes: [FeedRefreshOutcome] = []
        var eligible: [FeedRefreshTarget] = []

        for target in targets {
            if RefreshBackoff.shouldSkip(
                failedCount: target.failedCount,
                lastAttempt: target.lastRefreshAttemptAt,
                now: now
            ) {
                outcomes.append(.skipped(podcastID: target.podcastID))
            } else {
                eligible.append(target)
            }
        }

        for chunk in eligible.chunked(into: max(1, maxConcurrent)) {
            await withTaskGroup(of: FeedRefreshOutcome.self) { group in
                for target in chunk {
                    group.addTask { await self.refreshOne(target) }
                }
                for await outcome in group {
                    outcomes.append(outcome)
                }
            }
        }

        return outcomes
    }

    private func refreshOne(_ target: FeedRefreshTarget) async -> FeedRefreshOutcome {
        guard let url = URL(string: target.feedURL) else {
            return .failed(podcastID: target.podcastID, message: "无效的 Feed URL")
        }

        do {
            let response = try await fetcher.fetch(
                url: url,
                etag: target.etag,
                lastModified: target.lastModified
            )

            if response.notModified {
                return .notModified(
                    podcastID: target.podcastID,
                    etag: response.etag,
                    lastModified: response.lastModified
                )
            }

            let feed = try parser.parse(response.data)
            return .updated(
                podcastID: target.podcastID,
                feed: feed,
                etag: response.etag,
                lastModified: response.lastModified
            )
        } catch {
            return .failed(podcastID: target.podcastID, message: String(describing: error))
        }
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0, !isEmpty else { return isEmpty ? [] : [self] }
        return stride(from: 0, to: count, by: size).map {
            Array(self[$0..<Swift.min($0 + size, count)])
        }
    }
}
```

- [ ] **Step 6: 实现结果应用器**

`Feed/FeedRefreshApplier.swift`：

```swift
import Foundation
import SwiftData
import LarkFMKit

@MainActor
public struct FeedRefreshApplier {
    private let context: ModelContext
    private let repository: FeedRepository

    public init(context: ModelContext) {
        self.context = context
        self.repository = FeedRepository(context: context)
    }

    public func apply(_ outcomes: [FeedRefreshOutcome], at date: Date) throws {
        for outcome in outcomes {
            switch outcome {
            case .skipped:
                continue

            case let .notModified(podcastID, etag, lastModified):
                guard let podcast = try podcast(id: podcastID) else { continue }
                podcast.lastRefreshedAt = date
                podcast.lastRefreshAttemptAt = date
                podcast.refreshFailedCount = 0
                if let etag { podcast.httpETag = etag }
                if let lastModified { podcast.httpLastModified = lastModified }

            case let .updated(podcastID, feed, etag, lastModified):
                guard let podcast = try podcast(id: podcastID) else { continue }
                _ = try repository.upsert(
                    feed,
                    feedURL: podcast.feedURL,
                    fetchedAt: date,
                    etag: etag,
                    lastModified: lastModified
                )

            case let .failed(podcastID, _):
                guard let podcast = try podcast(id: podcastID) else { continue }
                podcast.refreshFailedCount += 1
                podcast.lastRefreshAttemptAt = date
            }
        }

        try context.save()
    }

    private func podcast(id: UUID) throws -> Podcast? {
        let descriptor = FetchDescriptor<Podcast>(
            predicate: #Predicate { $0.id == id }
        )
        return try context.fetch(descriptor).first
    }
}
```

- [ ] **Step 7: 运行测试确认通过**

Run:

```bash
swift test --package-path apps/apple/Packages/LarkFMKit
swift test --package-path apps/apple/Packages/LarkFMData
```

Expected: 两个包全部测试通过，退出码 0。

- [ ] **Step 8: 暂存改动**

```bash
git add apps/apple/Packages/LarkFMKit apps/apple/Packages/LarkFMData
```

---

### Task 9: 订阅列表、添加预览与播客详情

**Files:**
- Create: `apps/apple/LarkFM/Features/Subscriptions/SubscriptionListView.swift`
- Create: `apps/apple/LarkFM/Features/Subscriptions/AddFeedView.swift`
- Create: `apps/apple/LarkFM/Features/Library/PodcastDetailView.swift`
- Modify: `apps/apple/LarkFM/ContentView.swift`

**Interfaces:**
- Consumes: `FeedFetcher`、`FeedParser`、`FeedURL`、`FeedRepository`、`Podcast`、`Episode`。
- Produces: `SubscriptionListView`、`AddFeedView`、`PodcastDetailView`、完整侧边栏占位结构。

- [ ] **Step 1: 实现订阅列表**

`Features/Subscriptions/SubscriptionListView.swift`：

```swift
import SwiftUI
import SwiftData
import LarkFMData
import LarkFMDesign

struct SubscriptionListView: View {
    @Query(
        filter: #Predicate<Podcast> { $0.isSubscribed },
        sort: \Podcast.title
    )
    private var podcasts: [Podcast]

    @State private var showingAddFeed = false

    var body: some View {
        NavigationStack {
            Group {
                if podcasts.isEmpty {
                    ContentUnavailableView(
                        "尚未订阅",
                        systemImage: "dot.radiowaves.left.and.right",
                        description: Text("添加一个 RSS 地址开始收听。")
                    )
                } else {
                    List(podcasts) { podcast in
                        NavigationLink(value: podcast.id) {
                            PodcastRow(podcast: podcast)
                        }
                    }
                }
            }
            .navigationTitle("订阅")
            .toolbar {
                Button("添加订阅", systemImage: "plus") {
                    showingAddFeed = true
                }
            }
            .navigationDestination(for: UUID.self) { podcastID in
                PodcastDetailView(podcastID: podcastID)
            }
            .sheet(isPresented: $showingAddFeed) {
                AddFeedView()
            }
        }
    }
}

private struct PodcastRow: View {
    let podcast: Podcast

    var body: some View {
        HStack(spacing: LarkFMDesign.Spacing.m) {
            AsyncImage(url: podcast.artworkURL.flatMap(URL.init(string:))) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "waveform")
                    .font(.title2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.quaternary)
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(podcast.title.isEmpty ? String(localized: "未命名播客") : podcast.title)
                    .font(.headline)
                if !podcast.author.isEmpty {
                    Text(podcast.author)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
```

- [ ] **Step 2: 实现添加订阅弹窗**

`Features/Subscriptions/AddFeedView.swift`：

```swift
import SwiftUI
import LarkFMKit
import LarkFMData

struct AddFeedView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var input = ""
    @State private var state: LoadState = .idle
    @State private var preview: Preview?

    private enum LoadState: Equatable {
        case idle
        case loading
        case failed(String)
    }

    private struct Preview {
        let url: URL
        let feed: ParsedFeed
        let etag: String?
        let lastModified: String?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("添加订阅")
                .font(.title2)

            TextField("RSS 地址", text: $input)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await loadPreview() } }

            HStack(spacing: 8) {
                Button("抓取预览") {
                    Task { await loadPreview() }
                }
                .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || state == .loading)

                if state == .loading {
                    ProgressView().controlSize(.small)
                }
            }

            if case let .failed(message) = state {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            if let preview {
                previewContent(preview)
            }

            Spacer()

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("订阅") { subscribe() }
                    .disabled(preview == nil)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 460)
    }

    @ViewBuilder
    private func previewContent(_ preview: Preview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(preview.feed.title.isEmpty ? String(localized: "未命名播客") : preview.feed.title)
                .font(.headline)
            Text(preview.feed.author)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("共 \(preview.feed.episodes.count) 集")
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider()

            ForEach(Array(preview.feed.episodes.prefix(5)), id: \.guid) { episode in
                Text(episode.title)
                    .font(.callout)
                    .lineLimit(1)
            }
        }
    }

    private func loadPreview() async {
        guard let url = FeedURL.normalize(input) else {
            state = .failed(String(localized: "地址无效，请输入 HTTP 或 HTTPS 的 RSS 地址。"))
            return
        }

        state = .loading
        do {
            let response = try await FeedFetcher().fetch(url: url, etag: nil, lastModified: nil)
            let feed = try FeedParser().parse(response.data)
            preview = Preview(
                url: url,
                feed: feed,
                etag: response.etag,
                lastModified: response.lastModified
            )
            state = .idle
        } catch {
            preview = nil
            state = .failed(String(localized: "抓取失败：\(String(describing: error))"))
        }
    }

    private func subscribe() {
        guard let preview else { return }
        do {
            _ = try FeedRepository(context: context).upsert(
                preview.feed,
                feedURL: preview.url.absoluteString,
                fetchedAt: Date(),
                etag: preview.etag,
                lastModified: preview.lastModified
            )
            dismiss()
        } catch {
            state = .failed(String(localized: "保存失败：\(String(describing: error))"))
        }
    }
}
```

- [ ] **Step 3: 实现播客详情**

`Features/Library/PodcastDetailView.swift`：

```swift
import SwiftUI
import SwiftData
import LarkFMData
import LarkFMDesign

struct PodcastDetailView: View {
    let podcastID: UUID

    @Query private var podcasts: [Podcast]

    init(podcastID: UUID) {
        self.podcastID = podcastID
        _podcasts = Query(
            filter: #Predicate<Podcast> { $0.id == podcastID }
        )
    }

    var body: some View {
        if let podcast = podcasts.first {
            List {
                Section {
                    PodcastHeader(podcast: podcast)
                }

                Section("剧集") {
                    ForEach(sortedEpisodes(of: podcast)) { episode in
                        EpisodeRow(episode: episode)
                    }
                }
            }
            .navigationTitle(podcast.title.isEmpty ? String(localized: "未命名播客") : podcast.title)
        } else {
            ContentUnavailableView("播客不存在", systemImage: "questionmark.folder")
        }
    }

    private func sortedEpisodes(of podcast: Podcast) -> [Episode] {
        (podcast.episodes ?? []).sorted {
            ($0.pubDate ?? .distantPast) > ($1.pubDate ?? .distantPast)
        }
    }
}

private struct PodcastHeader: View {
    let podcast: Podcast

    var body: some View {
        HStack(alignment: .top, spacing: LarkFMDesign.Spacing.l) {
            AsyncImage(url: podcast.artworkURL.flatMap(URL.init(string:))) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "waveform")
                    .font(.largeTitle)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.quaternary)
            }
            .frame(width: 120, height: 120)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 6) {
                Text(podcast.title.isEmpty ? String(localized: "未命名播客") : podcast.title)
                    .font(.title2.bold())
                if !podcast.author.isEmpty {
                    Text(podcast.author)
                        .foregroundStyle(.secondary)
                }
                if !podcast.descriptionHTML.isEmpty {
                    Text(podcast.descriptionHTML)
                        .font(.callout)
                        .lineLimit(4)
                }
            }
        }
        .padding(.vertical, 8)
    }
}

private struct EpisodeRow: View {
    let episode: Episode

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(episode.title.isEmpty ? String(localized: "未命名剧集") : episode.title)
                .font(.headline)
            HStack(spacing: 8) {
                if let pubDate = episode.pubDate {
                    Text(pubDate, format: .dateTime.year().month().day())
                }
                if let duration = episode.durationSeconds {
                    Text(formattedDuration(duration))
                }
                if episode.isPlayed {
                    Text("已播放")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func formattedDuration(_ seconds: Int) -> String {
        let minutes = seconds / 60
        let hours = minutes / 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes % 60, seconds % 60)
        }
        return String(format: "%d:%02d", minutes, seconds % 60)
    }
}
```

- [ ] **Step 4: 接入根视图**

`ContentView.swift` 替换为：

```swift
import SwiftUI
import LarkFMData

struct RootView: View {
    @State private var selection: SidebarItem? = .subscriptions

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Label("订阅", systemImage: "dot.radiowaves.left.and.right")
                    .tag(SidebarItem.subscriptions)
                Label("资料库", systemImage: "books.vertical")
                    .tag(SidebarItem.library)
                Label("下载", systemImage: "arrow.down.circle")
                    .tag(SidebarItem.downloads)
                Label("搜索", systemImage: "magnifyingglass")
                    .tag(SidebarItem.search)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        } detail: {
            switch selection ?? .subscriptions {
            case .subscriptions:
                SubscriptionListView()
            case .library, .downloads, .search:
                ContentUnavailableView("待实现", systemImage: "hammer")
            }
        }
        .frame(minWidth: 900, minHeight: 560)
    }
}

enum SidebarItem: Hashable {
    case subscriptions
    case library
    case downloads
    case search
}

struct SettingsPlaceholderView: View {
    var body: some View {
        Text("设置")
            .padding(20)
    }
}
```

- [ ] **Step 5: 把新增 Swift 文件加入 app target**

调用 `xcode-project-setup` skill，把以下文件加入 `LarkFM` target 的 Compile Sources：

- `LarkFM/Features/Subscriptions/SubscriptionListView.swift`
- `LarkFM/Features/Subscriptions/AddFeedView.swift`
- `LarkFM/Features/Library/PodcastDetailView.swift`

- [ ] **Step 6: 构建并手工验收订阅链路**

Run:

```bash
cd apps/desktop/test/test-data
python3 -m http.server 8123
```

另开终端：

```bash
cd apps/apple
xcodebuild -scheme LarkFM -destination 'platform=macOS' build
```

打开构建产物，执行：

1. 点击工具栏加号，输入 `http://127.0.0.1:8123/anyway_rss.xml`，点击「抓取预览」。
2. 确认预览显示标题与剧集数。
3. 点击「订阅」，确认列表出现该播客。
4. 打开播客详情，确认剧集按发布时间倒序展示。
5. 重复添加同一 URL，确认不会产生第二条播客。

Expected: 五步全部符合预期；Xcode 构建输出 `** BUILD SUCCEEDED **`。

- [ ] **Step 7: 暂存改动**

```bash
git add apps/apple/LarkFM apps/apple/LarkFM.xcodeproj/project.pbxproj
```

---

### Task 10: 刷新调度器与生命周期接入

**Files:**
- Create: `apps/apple/LarkFM/App/RefreshScheduler.swift`
- Modify: `apps/apple/LarkFM/MyApp.swift`
- Modify: `apps/apple/LarkFM/Features/Subscriptions/SubscriptionListView.swift`

**Interfaces:**
- Consumes: `FeedRefreshCoordinator`、`FeedRefreshApplier`、`FeedRefreshTarget`、`FeedFetcher`、`Podcast`。
- Produces: `RefreshScheduler.start(intervalMinutes:)`、`stop()`、`refreshNow()`。

- [ ] **Step 1: 实现刷新调度器**

`App/RefreshScheduler.swift`：

```swift
import Foundation
import Observation
import SwiftData
import LarkFMData
import LarkFMKit

@MainActor
@Observable
final class RefreshScheduler {
    private let context: ModelContext
    private let coordinator: FeedRefreshCoordinator
    private var timerTask: Task<Void, Never>?
    private(set) var lastError: String?

    init(
        context: ModelContext,
        coordinator: FeedRefreshCoordinator = FeedRefreshCoordinator(fetcher: FeedFetcher())
    ) {
        self.context = context
        self.coordinator = coordinator
    }

    func start(intervalMinutes: Int) {
        stop()

        timerTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                await self.refreshNow()
                try? await Task.sleep(for: .seconds(intervalMinutes * 60))
            }
        }
    }

    func stop() {
        timerTask?.cancel()
        timerTask = nil
    }

    func refreshNow() async {
        do {
            let descriptor = FetchDescriptor<Podcast>(
                predicate: #Predicate { $0.isSubscribed }
            )
            let podcasts = try context.fetch(descriptor)
            let targets = podcasts.map { podcast in
                FeedRefreshTarget(
                    podcastID: podcast.id,
                    feedURL: podcast.feedURL,
                    etag: podcast.httpETag,
                    lastModified: podcast.httpLastModified,
                    failedCount: podcast.refreshFailedCount,
                    lastRefreshAttemptAt: podcast.lastRefreshAttemptAt
                )
            }

            let outcomes = await coordinator.refresh(targets: targets)
            try FeedRefreshApplier(context: context).apply(outcomes, at: Date())
            lastError = nil
        } catch {
            lastError = String(describing: error)
        }
    }
}
```

- [ ] **Step 2: 把调度器加入 app target**

调用 `xcode-project-setup` skill，把 `LarkFM/App/RefreshScheduler.swift` 加入 `LarkFM` target 的 Compile Sources。

- [ ] **Step 3: 在 App 入口注入调度器**

`MyApp.swift` 替换为：

```swift
import SwiftData
import SwiftUI
import LarkFMData

@main
struct LarkFMApp: App {
    private let container: ModelContainer
    @State private var scheduler: RefreshScheduler

    init() {
        let container: ModelContainer
        do {
            container = try LarkFMStore.container()
        } catch {
            fatalError("无法打开本地数据库: \(error)")
        }

        self.container = container
        _scheduler = State(initialValue: RefreshScheduler(context: container.mainContext))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .modelContainer(container)
                .environment(scheduler)
        }

        #if os(macOS)
        Settings {
            SettingsPlaceholderView()
                .modelContainer(container)
        }
        #endif
    }
}
```

- [ ] **Step 4: 订阅页接入刷新按钮与定时器**

在 `SubscriptionListView` 中补充：

```swift
@Environment(RefreshScheduler.self) private var scheduler
```

在 `.toolbar` 里追加：

```swift
Button("刷新全部", systemImage: "arrow.clockwise") {
    Task { await scheduler.refreshNow() }
}
```

在 `NavigationStack` 上追加：

```swift
.onAppear {
    scheduler.start(intervalMinutes: 60)
}
.onDisappear {
    scheduler.stop()
}
```

- [ ] **Step 5: 构建并验收刷新**

Run:

```bash
cd apps/desktop/test/test-data
python3 -m http.server 8123
```

另开终端：

```bash
cd apps/apple
xcodebuild -scheme LarkFM -destination 'platform=macOS' build
```

打开应用，执行：

1. 订阅 `http://127.0.0.1:8123/anyway_rss.xml`。
2. 点击「刷新全部」。
3. 再次点击「刷新全部」，观察服务端日志出现 `304` 条件请求。
4. 用文本编辑器修改本地 `anyway_rss.xml` 的标题，再刷新，确认列表标题更新。
5. 关闭本地 HTTP 服务后点击刷新，确认应用不崩溃；再次打开服务后刷新，确认恢复。

Expected: 五步全部符合预期；构建输出 `** BUILD SUCCEEDED **`。

- [ ] **Step 6: 运行全部测试**

Run:

```bash
swift test --package-path apps/apple/Packages/LarkFMKit
swift test --package-path apps/apple/Packages/LarkFMData
```

Expected: 两个包全部通过，退出码 0。

- [ ] **Step 7: 暂存改动**

```bash
git add apps/apple/LarkFM apps/apple/LarkFM.xcodeproj/project.pbxproj
```

---

## 阶段验收

完成本计划后应满足：

- macOS app 可构建、可启动，App Sandbox 与网络 entitlement 生效。
- 能添加 RSS 订阅、预览、入库、去重、取消订阅与删除。
- 能解析 RSS 2.0 + iTunes 命名空间，字段归一化通过 `packages/contracts/feeds/cases` 的测试。
- 手动刷新与 60 分钟定时刷新可用，失败按 `2^n` 分钟退避、上限 24 小时。
- `swift test` 两个包全绿；`xcodebuild` 构建成功。

下一阶段计划（播放、队列、收藏与历史）在本阶段验收后另行编写，避免计划中混入尚未验证的播放器设计。

## Execution Handoff

计划已保存到 `docs/superpowers/plans/2026-10-29-apple-macos-01-foundation-feed.md`。两种执行方式：

1. **Subagent-Driven（推荐）**：每个任务派发独立 subagent，任务间做两阶段 review。
2. **Inline Execution**：在当前会话按任务顺序执行，设检查点复审。

请选择执行方式；若选择 Subagent-Driven，我会调用 `superpowers:subagent-driven-development`。
