# LarkFM macOS 原生客户端设计（SwiftUI + SwiftData，本地优先）

> 已取代：当前方案见 [全原生客户端技术方案](2026-10-29-native-platform-architecture.md)。Apple 从零开发，旧 Flutter 只作功能参考；共享业务内核与 iOS/macOS 平台适配按新方案实施。下文为历史提案。

- 状态：已取代（历史提案）
- 日期：2026-10-29
- 决策：macOS 先行，纯本地 SwiftData，云同步后置
- 影响范围：`apps/apple` 的工程结构、技术选型、功能范围与交付顺序
- 取代关系：与 [2026-10-22-native-monorepo-design.md](2026-10-22-native-monorepo-design.md) 的 4.1 节（Apple 使用 GRDB）与 6.3 节（P2 才做 Apple）冲突；本设计在 **macOS 客户端范围内**取代这两处结论，同步协议、Feed 归一化、设计 token 等跨端契约仍然有效
- 不包含：iOS 页面实现、iCloud/CloudKit 同步、Supabase 同步、Android/Windows 客户端、OPML 导入、Flutter 存量数据迁移

## 1. 背景与决策

现有 monorepo 设计选择「三端独立实现 + 共享契约」，Apple 端原计划使用 GRDB + Supabase，排在 Android 之后。实际情况是：

- 维护者为 1–2 人，同时推进三端会让每一端都停留在半成品状态。
- 同步引擎（拉取、推送、合并、墓碑、游标）本身就是独立的大模块，在单端尚未跑通前接入会放大调试成本。
- `apps/apple` 目前只有占位视图，没有任何业务代码，是拆包和改技术栈成本最低的时刻。

因此本设计调整为：

- 先交付 macOS 单端，iOS target 保留为空壳。
- 本地数据库使用 SwiftData，不再引入 GRDB。
- 云同步（CloudKit 或 Supabase）暂不接入，但数据模型与模块边界为后续接入预留位置。
- 功能范围取「核心可用」，不追求功能矩阵 F0 的全量能力。

技术栈固定为 Swift 6（严格并发）、SwiftUI、SwiftData、AVFoundation、Foundation `XMLParser`、`URLSession`。最低版本沿用工程现状：macOS 14.6。当前工程 `SWIFT_VERSION` 为 5.0，实施第一步改为 6.0；需要 Xcode 16 或更高版本（Swift 6 语言模式与 Swift Testing）。

实施时在 `docs/adr/` 补一条 ADR，记录「macOS 先行、SwiftData 取代 GRDB、同步后置」这一决策及取代范围。

## 2. 目标与非目标

目标：

- macOS 上完成订阅、刷新、播放、队列、收藏、历史、下载、本地搜索、设置的核心闭环。
- 工程拆为三个本地 Swift Package + 薄 app target，领域逻辑和持久化逻辑可以脱离 UI 测试。
- RSS 解析与归一化对齐 `packages/contracts` 的 v1 规则，为将来三端一致打基础。
- 建立可重复的构建与测试命令，作为 Apple 端的交付门。

非目标：

- 不做 iCloud/CloudKit 同步，不做 Supabase 登录与同步。
- 不做 iOS 页面；iOS 构建目标保留，但不纳入首版构建与验收。macOS 专属 API（`Settings` scene、菜单命令、窗口 API）用 `#if os(macOS)` 隔离，避免恢复 iOS 时重构；三个 Swift Package 首版只声明 macOS 14 平台。
- 不做 OPML 导入、通知、小组件、App Intents、分享扩展。
- 不做多窗口、菜单栏增强与窗口状态恢复。
- 不迁移 Flutter/Isar 的存量数据；macOS 首版从空库开始。
- 不追求与 Flutter 端一致的下载文件名或数据库文件位置。

## 3. 架构

### 3.1 模块划分

`LarkFMKit`（纯 Swift，不依赖 SwiftUI 与 SwiftData）：

- RSS 2.0 与 iTunes 命名空间的解析、归一化、fallback 链。
- 日期与时长解析（ISO 8601、RFC 822、`HH:MM:SS` / `MM:SS` / 纯秒数）。
- 身份规则：GUID 缺失时的 `auto_guid` 规则、iTunes ID 归一化、Feed URL 规范化。
- 播放状态机：倍速、快进快退、睡眠定时器、续播位置、完成判定。
- 解析结果 DTO（`ParsedFeed`、`ParsedEpisode`）与可注入的时钟协议；不定义仓储协议。

`LarkFMData`（SwiftData 与文件系统）：

- `@Model` 实体、`SchemaV1`、`ModelContainer` 构建与迁移入口。
- 仓储实现：播客、剧集、播放历史、收藏、队列。
- Feed 刷新编排：抓取、解析调用、去重写入、退避计数。
- `DownloadManager`：下载状态机、断点续传、文件落盘、清理。
- 文件存储路径计算与应用容器目录管理。

`LarkFMDesign`：

- 颜色、字体、字号、间距、圆角常量。`packages/design/generator` 目前为空，先手写常量，生成器落地后替换为生成物，调用点不变。
- 通用 SwiftUI 组件：封面占位、空状态、加载态、列表行。

`LarkFM` app target：

- SwiftUI 页面、`@Query`、`NavigationSplitView`、`Settings` scene。
- `PlaybackService`：`AVPlayer` 封装、`MPNowPlayingInfoCenter`、`MPRemoteCommandCenter`。
- 应用生命周期、依赖装配、菜单命令与快捷键。
- iOS 目标保留，首版不新增页面、不纳入构建验收；macOS 专属 API 用 `#if os(macOS)` 隔离。

依赖方向固定为 `App → Data → Kit`、`App → Design`。`Design` 不依赖其他包；`Kit` 不依赖任何 Apple UI 或持久化框架。UI 直接 `@Query` SwiftData 实体，不再额外定义一套领域值类型。领域逻辑与持久化的解耦程度换取更少的样板代码，这一交换在 1–2 人规模下成立；将来同步引擎需要纯逻辑测试时，以值类型快照作为引擎输入。

### 3.2 目录结构

```text
apps/apple/
├── LarkFM.xcodeproj
├── LarkFM/
│   ├── App/                 # 入口、依赖装配、生命周期
│   ├── Features/
│   │   ├── Subscriptions/   # 订阅列表、添加与预览
│   │   ├── Library/         # 播客详情、剧集列表、收藏、历史
│   │   ├── Player/          # 播放页、迷你播放条、队列
│   │   ├── Downloads/       # 下载列表与清理
│   │   ├── Search/          # 本地搜索
│   │   └── Settings/        # 设置页
│   ├── Services/            # PlaybackService、生命周期适配
│   └── Resources/           # Assets、String Catalog、占位图
└── Packages/
    ├── LarkFMKit/
    ├── LarkFMData/
    └── LarkFMDesign/
```

三个 Package 使用本地 SPM 引用，版本由仓库内路径管理，不做远程分发。

### 3.3 并发模型

- Swift 6 严格并发检查，所有跨 actor 传递的 DTO 必须 `Sendable`。
- UI 与 `PlaybackService` 标记 `@MainActor`，播放进度回写与界面更新不跨线程。
- `FeedRefreshCoordinator` 使用 `actor`；`DownloadManager` 用 `@MainActor` 串行管理队列与状态，文件追加写入交给独立的 `DownloadFileWriter` actor，避免磁盘 I/O 阻塞界面。
- 网络与解析在后台执行，结果以值类型回到 MainActor 写入 `ModelContext`。`ModelContext` 不跨 actor 传递；后台写入使用独立的 `ModelContext(container)`。

## 4. 数据模型

使用 `VersionedSchema` 从第一天定义 `SchemaV1`，后续字段变更通过新版本 schema 与 `MigrationPlan` 完成，不做破坏性重建。

CloudKit 兼容约束从第一天执行，避免将来开启 iCloud 同步时重写模型：所有属性必须有默认值或为可选；所有关系必须是可选并显式声明 inverse；不使用 `@Attribute(.unique)`；不依赖数据库层唯一约束。

### 4.1 Podcast

- `id: UUID`，默认 `UUID()`。
- `feedURL: String`，默认空串。应用层唯一键，写入前先按规范化后的 URL 查询。
- `itunesID: Int?`，来自 `itunes:id`，仅用于将来同步身份。
- `title`、`author`、`descriptionHTML`、`siteURL`：字符串，默认空串。
- `language`、`copyright`、`ownerName`、`ownerEmail`：可选字符串，缺失为 `nil`。
- `artworkURL: String?`，缺失为 `nil`，UI 使用本地占位图。
- `categories: [String]`、`keywords: [String]`，默认空数组；解析时按契约去重保序。
- `isExplicit: Bool`，默认 `false`。
- `searchText: String`，默认空串。标题、作者、简介、关键词、分类拼接后小写化，仅用于搜索。
- `isSubscribed: Bool`，默认 `false`。
- `subscribedAt: Date?`。
- `lastRefreshedAt: Date?`。
- `lastRefreshAttemptAt: Date?`，最后一次刷新尝试时间，成功或失败都更新，用于计算退避窗口。
- `lastBuildDate: Date?`，来自 `channel.lastBuildDate`，缺失时为本轮抓取时间。
- `refreshFailedCount: Int`，默认 0。
- `httpETag: String?`、`httpLastModified: String?`，用于条件请求。
- `episodes: [Episode]?`，关系 inverse 指向 `Episode.podcast`。

### 4.2 Episode

- `id: UUID`，默认 `UUID()`。
- `guid: String`，默认空串。归一化后由解析器保证非空。
- `itunesID: Int?`。
- `podcast: Podcast?`。
- `title`、`descriptionHTML`、`audioURL`、`link`：字符串，默认空串。
- `author: String?`，缺失为 `nil`。
- `audioMimeType: String`，默认 `"audio/mpeg"`。
- `pubDate: Date?`。
- `durationSeconds: Int?`。
- `isExplicit: Bool`，默认 `false`。
- `artworkURL: String?`。
- `searchText: String`，默认空串。标题、作者、简介拼接后小写化的冗余字段，仅用于搜索。
- 播放投影：`isPlayed: Bool`（默认 `false`）、`playProgressSeconds: Double`（默认 0）、`lastPlayedAt: Date?`。
- 下载字段：`downloadStateRaw: String`（默认 `"none"`）、`downloadedRelativePath: String?`、`downloadProgress: Double`（默认 0）、`byteSize: Int64?`。
- 关系 inverse：`playbackRecord: PlaybackRecord?`、`favorite: Favorite?`、`queueItem: QueueItem?`。

应用层唯一键是 `(podcast.id, guid)`。`audioURL` 为空串的剧集允许存在，但 UI 标记为不可播放。`Episode` 上的 `isPlayed`、`playProgressSeconds`、`lastPlayedAt` 是播放历史的冗余投影，只用于列表展示；两者由同一写入路径在同一事务内更新，读取进度以 `PlaybackRecord` 为准。

### 4.3 PlaybackRecord

- `id: UUID`。
- `episode: Episode?`。
- `progressSeconds: Double`，默认 0。
- `isCompleted: Bool`，默认 `false`。
- `lastPlayedAt: Date?`。

### 4.4 Favorite

- `id: UUID`。
- `episode: Episode?`。
- `createdAt: Date`，默认当前时间。

### 4.5 QueueItem

- `id: UUID`。
- `episode: Episode?`。
- `position: Double`，默认 0。
- `addedAt: Date`，默认当前时间。

队列使用分数索引：队尾追加取当前最大位置加 1024；插入两点之间取中点；当中点与相邻位置的间隔小于 `1e-6` 时，在同一个事务内对全部位置重新编号。这样重排只写一条记录，避免整表更新。

### 4.6 设置

设置使用 `UserDefaults` + `@AppStorage`，不建 SwiftData 实体。键统一加 `settings.` 前缀。将来需要跨设备同步设置时迁移到 `NSUbiquitousKeyValueStore`，不进入用户数据同步。

### 4.7 删除规则

- 删除播客时级联删除其剧集。
- 删除剧集时级联删除对应的播放历史、收藏与队列项。
- 删除下载中的剧集前先取消下载任务并删除临时文件。
- 取消订阅只置 `isSubscribed = false`，保留剧集与播放历史；用户显式删除播客才执行级联删除。

## 5. 功能范围

首版「核心可用」包含：

- 订阅：URL 添加、抓取预览、确认订阅、取消订阅、删除播客、定时刷新、手动刷新、失败退避。
- 播放：播放/暂停、进度拖动、倍速（0.5×–3×）、±15/30 秒、连续播放、睡眠定时器（倒计时或播完当前集）、系统媒体控制与播放信息。
- 队列：加入队首/队尾、移除、拖拽重排、播放下一集。
- 收藏与历史：收藏/取消收藏、播放进度、完成状态、历史列表。
- 下载：单集与播客整档下载、暂停/恢复/取消、断点续传、并发上限、按类型/按播客/保留最近 N 集清理。
- 本地搜索：播客与剧集，200ms 防抖。
- 设置：刷新间隔、默认倍速、跳过步长、下载并发、自动下载策略、缓存清理、播放行为。

不包含单集通知、OPML、智能播放列表、播放统计、多窗口。

## 6. 服务与流程

### 6.1 订阅与预览

1. 用户输入 RSS URL，按契约规范化（去空白、补全 scheme、拒绝非 HTTP(S)）。
2. `FeedRefreshCoordinator` 发起条件请求，超时 30 秒，带应用 User-Agent。
3. `LarkFMKit` 解析并归一化为值类型结果，不写库。
4. UI 展示预览：标题、作者、封面、剧集总数、最近 5 集。解析失败展示可重试的错误，不产生任何本地记录。
5. 用户确认后写入：按 `feedURL` 查找或插入 `Podcast`，置 `isSubscribed = true` 并记录 `subscribedAt`，按 `(podcast, guid)` 去重插入剧集。
6. 重复订阅同一 URL 时直接打开已有播客，不新建记录。

### 6.2 刷新与退避

- 触发点：应用启动、应用运行期间的定时器、用户手动刷新。启动刷新在后台异步执行，不阻塞窗口显示。
- macOS 没有 `BGTaskScheduler`（该能力属于 iOS/iPadOS），刷新只在前台运行；应用退出后不刷新。
- 定时器间隔由设置决定：15、30、60、180、360 分钟或仅手动，默认 60 分钟。
- 单次刷新按播客串行或小并发执行，避免同时抓取大量 feed；默认并发 2。
- 条件请求命中 304 时只更新 `lastRefreshedAt`，不重写剧集。
- 成功后退避计数归零；失败时计数加一，下次跳过，等待时间取 `min(2^失败次数 分钟, 24 小时)`。
- 合并规则：只更新目录字段（标题、作者、简介、封面、站点链接、语言、版权、`lastBuildDate`）；一律不覆盖 `isPlayed`、`playProgressSeconds`、`lastPlayedAt`、下载状态、下载进度、下载路径。
- 已存在剧集以 `guid` 匹配；解析结果内 GUID 重复时保留第一条。GUID 缺失时按契约使用 `auto_guid:<enclosure url>`，再缺失时使用 `auto_guid:index_<序号>`。

### 6.3 播放

- `PlaybackService` 持有单个 `AVPlayer`，切换剧集时替换 `AVPlayerItem`。
- 播放位置每 5 秒以及暂停、跳转、切集、退出时回写 `PlaybackRecord` 与 `Episode.playProgressSeconds`。
- 续播：开始播放时若已有进度且未完成，定位到该进度；距离结尾 5 秒内或进度达到 98% 视为完成，清零续播位置并置 `isCompleted`。
- 倍速范围 0.5×–3.0×，按 0.25 步进；设置中的默认倍速在首次播放时应用。
- 跳过步长可选 15/30/45/60 秒，前后独立配置。
- 睡眠定时器支持「N 分钟后暂停」与「播完当前集暂停」，触发后暂停并清除定时器。
- 连续播放：当前集结束后按队列取下一集；队列为空时，按当前播客剧集 `pubDate` 升序取当前集之后的下一集，没有则停止。
- 系统集成：`MPNowPlayingInfoCenter` 写入标题、作者、封面、时长、当前时间、播放速率；`MPRemoteCommandCenter` 注册播放、暂停、上一集、下一集、快进、快退。
- 播放失败或系统休眠时暂停并保留进度；唤醒后由用户手动继续。

### 6.4 队列

- 加入队首取当前最小位置减 1024；加入队尾取最大位置加 1024。
- 拖拽重排后只更新被移动项的位置；间隔不足时重排全部位置。
- 同一剧集重复加入时移动到新位置，不产生重复行。
- 队列只存剧集引用，不复制剧集字段。

### 6.5 收藏与历史

- 收藏是布尔状态，切换时插入或删除 `Favorite`。
- 历史由 `PlaybackRecord` 驱动，列表按 `lastPlayedAt` 倒序，展示进度与完成状态。
- 清除历史时删除 `PlaybackRecord`，同时把相关 `Episode` 的 `isPlayed`、`playProgressSeconds`、`lastPlayedAt` 重置；不清除剧集与下载文件。

### 6.6 下载

- `DownloadManager` 为 `@MainActor`，通过 `HTTPRangeTransport` 按 4 MiB 分块请求并追加写入临时文件；macOS 不依赖后台会话跨进程续传。
- 断点续传使用 `Range: bytes=<已下载字节>-<结束字节>`，服务端返回 206 与 `Content-Range` 时继续；返回 200 表示忽略 Range，必须删除临时文件从头下载。
- 临时文件使用 `audio/<uuid>.part`，完成后再移动到 `audio/<uuid>.<ext>`；暂停与失败保留临时文件，取消则删除。
- 并发上限默认 2，可在设置中调整。
- 文件写入应用容器内的 `Application Support/studio.mellowbit.larkfm/audio/`，数据库只存相对路径。
- 文件名：`SHA-256("larkfm:audio:" + feedURL + "|" + guid)` 取前 32 位十六进制，按 UUID 形式分段，版本位固定为 4、变体位固定为 8/9/a/b，追加音频扩展名（取 `audioURL` 路径扩展名，无法识别时按 `audioMimeType` 映射，仍无法确定时用 `.mp3`）。使用 `feedURL + guid` 而不是音频 URL，是因为带签名或过期参数的音频 URL 会变化，用 URL 命名会产生重复文件和孤儿文件。Flutter 端使用 `tinycast:audio:{episodeId}`，两套命名互不兼容，这是故意的：两端不共享下载文件，Apple 端也没有 Flutter 的 episode 自增 ID。
- 状态机：`none → pending → downloading → completed`，中途可进入 `paused` 或 `failed`；恢复从 `paused`/`failed` 回到 `downloading`。
- 取消下载删除临时文件，状态回到 `none`。
- 完成时校验文件存在且大小大于 0，再写入 `downloadedRelativePath` 与 `byteSize`。
- 清理策略：按类型（全部音频/仅已播放/仅未播放）、按播客、保留每档最近 N 集。删除文件与清空数据库路径在同一流程内完成，失败时保留记录以便重试。

### 6.7 搜索

- 输入 200ms 防抖后查询，范围可选全部、播客、剧集。
- 匹配播客与剧集的 `searchText`（小写化拼接字段），查询串同样小写化。
- SwiftData 没有 FTS5，首版使用谓词 `contains`；结果上限 200 条，超出时提示缩小范围。
- 规模变大后在 `LarkFMData` 内增加 SQLite FTS5 旁路索引，搜索接口不变，UI 不改。

### 6.8 设置

设置项与默认值：

- 刷新间隔：60 分钟；选项 15/30/60/180/360 分钟、仅手动。
- 默认倍速：1.0×。
- 快退/快进步长：15 秒 / 30 秒。
- 下载并发：2。
- 自动下载：关闭；可选「订阅后自动下载最新 N 集」，默认 3 集，范围 1–10。
- 清理保留数量：每档最近 10 集。
- 连续播放：开启。
- 睡眠定时器默认时长：30 分钟。

### 6.9 界面与导航

- `NavigationSplitView`：侧边栏为订阅、资料库（收藏/历史）、下载、搜索；详情区按选择切换。
- 底部固定迷你播放条，点击进入播放页。
- `Settings` scene 承载设置；菜单命令提供播放/暂停、上一集、下一集与快捷键。
- 封面缺失时使用本地占位图，不发起远程占位请求。
- 空状态、错误提示、权限说明进入 String Catalog（zh-Hans / en），解析器不注入任何语言的兜底文案。

## 7. 契约对齐

- RSS 归一化逐条对齐 `packages/contracts` 的 3.5 节：标题、作者、描述、封面、站点链接、语言、版权、分类、关键词、显式标志、Owner、`lastBuildDate`、剧集数量、GUID、发布日期、音频、时长、剧集作者。
- 日期解析先 ISO 8601，再 RFC 822；支持 EST/EDT/CST/CDT/MST/MDT/PST/PDT 固定偏移，未知缩写按 UTC；解析失败返回 `nil`，播客 `lastBuildDate` 与剧集 `pubDate` 回退到本轮抓取时间。
- 时钟通过协议注入，解析器不直接调用 `Date()`；测试固定时钟。
- 非 UTF-8：至少支持可解码的 UTF-16；GBK 等 `XMLParser` 不支持的编码作为错误用例，整份 feed 失败，不产生半条记录。
- 夹具放在 `packages/contracts/feeds/cases/`，每个用例一个目录，至少包含 `meta.json`（场景说明、固定时钟 `now`、预期错误类型）与 `input.xml`。基础成功用例额外提供 `expected.json`，作为完整的归一化输出；边界与错误用例由测试做字段级或错误类型断言。首版至少补齐：基础 RSS、缺 GUID、GUID 重复、多 enclosure、CDATA、iTunes 命名空间、日期异常、非 UTF-8、空 channel、缺封面、时长变体、损坏 XML。现有 `apps/desktop/test/test-data/anyway_rss.xml` 可作为第一个基础样本迁入。
- 本版本不实现同步，因此 `packages/contracts/sync` 的黄金用例不执行，Apple 端在契约测试入口标记为跳过。

## 8. 测试与验收

测试分层：

- `LarkFMKit`：Swift Testing。解析器用夹具驱动；日期、时长、GUID、身份规范化用参数化用例；播放状态机覆盖续播、完成判定、睡眠定时器、跳过边界。
- `LarkFMData`：内存 `ModelContainer`（`ModelConfiguration(isStoredInMemoryOnly: true)`）。覆盖按 `feedURL` 去重、按 `(podcast, guid)` 去重、刷新不覆盖本地播放与下载字段、条件请求 304、队列分数索引与重排、级联删除、下载状态机（用假传输实现模拟分块、失败、暂停、恢复）。
- `LarkFM` app：关键路径手工验收——添加订阅、播放与续播、倍速、睡眠定时器、系统媒体控制、下载与断点续传、清理、搜索、设置持久化。

构建与测试命令（在仓库根目录执行）：

```bash
cd apps/apple
xcodebuild -scheme LarkFM -destination 'platform=macOS' build
swift test --package-path Packages/LarkFMKit
swift test --package-path Packages/LarkFMData
```

交付门：以上三条命令全部退出码 0；手工验收项有记录。iOS 构建不纳入本轮交付门。`apps/desktop` 的 `flutter analyze` 与 `flutter test` 门不变，只约束 Flutter 工程。

## 9. 实施顺序

1. M1：三个 Swift Package 骨架、Swift 6 并发设置、`SchemaV1`、app target 能构建并打开空窗口。
2. M2：RSS 解析与夹具、订阅与预览、刷新与退避、播客与剧集列表。
3. M3：播放服务、播放页与迷你播放条、续播、倍速、跳过、睡眠定时器、系统媒体控制、队列、收藏与历史。
4. M4：下载与断点续传、清理、本地搜索、设置页。
5. M5：菜单命令与快捷键、空状态与错误态、性能与最低版本验收、补文档。

每个里程碑结束都跑第 8 节的构建与测试命令，M3 与 M4 结束各做一次手工验收。

## 10. 风险与对策

- SwiftData 能力边界：没有 FTS5，复杂查询与迁移控制弱于 GRDB。对策是搜索先用冗余字段与结果上限，规模上来后加 SQLite FTS5 旁路；迁移从 `SchemaV1` 开始版本化；列表查询使用 `FetchDescriptor` 分页，避免 `@Query` 全量加载。
- SwiftData 在 macOS 上的稳定性：发布前在 14.6 与最新系统各跑一轮，重点验证迁移、关系级联与列表刷新。
- 同步后置的债：将来接 CloudKit，模型已按兼容约束设计，但只能同步用户状态，全局目录仍靠各端抓 RSS；将来接 Supabase，需要补 `serverID`、墓碑、`pendingSync` 与同步引擎，属于一次独立开发，不是配置开关。
- 模型演进：同步阶段需要新增云端 ID 与簿记字段，必须通过 `SchemaV2` 迁移完成，不允许删除或重建数据库。
- 刷新受限：macOS 不能在应用退出后刷新，用户感知为「打开应用才更新」；在设置页明确说明，并提供手动刷新。
- 沙盒权限：工程已启用 App Sandbox，但当前没有 entitlements 文件。实施时新增 `LarkFM/LarkFM.entitlements`，包含 `com.apple.security.app-sandbox` 与 `com.apple.security.network.client`，并在两个 build configuration 设置 `CODE_SIGN_ENTITLEMENTS`；下载写入应用容器不需要额外授权；将来做 OPML 导入时再加 `com.apple.security.files.user-selected.read-only`。
- 搜索性能：剧集数量达到数万后 `contains` 变慢；以结果上限和 `searchText` 冗余字段兜底，超过阈值触发 FTS5 旁路。
- 契约漂移：解析规则和 `packages/contracts` 可能分叉；以共享夹具为唯一验收依据，新增规则先改契约再改实现。

## 11. 未来同步路径

CloudKit：

- 前提是模型满足本文第 4 节的兼容约束；开启时增加 iCloud capability 与容器，`ModelConfiguration` 指定 CloudKit 数据库。
- 只同步用户状态（订阅、收藏、历史、队列、设置可另用 `NSUbiquitousKeyValueStore`），不同步全局播客/剧集目录。
- 冲突解决由系统按字段/记录 last-writer-wins 完成，无法复刻同步协议 v1 的自定义合并规则；队列位置冲突以 LWW 为准，接受偶发顺序抖动。
- 与 Android/Windows 不互通；跨平台阶段必须另接 Supabase 或做数据迁移。

Supabase：

- 需要新增 `serverID` 字段、`pendingSync` 标记、墓碑存储、游标与推送快照，并实现 `packages/contracts/sync` 的 v1 引擎。
- 该工作以现有 Flutter `sync_service.dart` 为行为参考，但不复用其代码。

两者都暂不实施；本设计只保证模块边界和模型不会被锁死。

## 12. 未决事项

- `packages/design/generator` 尚未实现，`LarkFMDesign` 首版手写 token；生成器落地后切换，调用点不变。
- `packages/i18n` 为空，首版使用 String Catalog 的 `zh-Hans` 与 `en`，key 命名在 i18n 流程建立后统一。
