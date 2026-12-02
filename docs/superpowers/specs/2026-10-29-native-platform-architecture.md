# LarkFM 全原生客户端技术方案

- 日期：2026-10-29
- 平台方向更新于 2026-12-03。各平台独立实现，优先采用原生技术。Apple 使用 Swift + SwiftUI，Android 计划使用 Kotlin + Jetpack Compose，Windows 沿用 C# + .NET + WinUI 3 方案，Linux 暂定 MyGo + Go。
- 旧 Flutter 客户端 `apps/desktop` 暂停开发，保留作功能和业务逻辑参考。
- 范围：平台选型、Apple 架构、共享契约、数据边界、系统服务与交付阶段

## 实现现状（2026-12-01）

- macOS：订阅、刷新、播放、队列、收藏、历史、下载、搜索和 OPML 在 `LarkFMCore`、`LarkFMInfrastructure` 与共享 Feature 中。启动默认关闭账号与同步。
- iOS：独立 target。界面复用共享 `RootShellView`。M5 暂缓，不把 iOS 壳回写进 macOS。
- linux-mygo：L6（登录、pull/push、墓碑、周期同步）。实机 Supabase 与安装包不是本机开发门。
- Android 没有 Gradle 工程，Windows 工程未创建。
- 验收清单里的用例仍要单独勾选。本文不代替验收记录。

配套开发文档：[MVP 范围与产品规则](2026-10-29_mvp_scope.md)、[分阶段交付计划](../plans/2026-10-29_mvp_delivery_plan.md)、[验收清单](2026-10-29_mvp_acceptance.md)。这些文档细化 macOS 首版范围与执行方式。验收是否通过以清单记录为准。

## 1. 决策与取代关系

这是一次从零实现的产品重建。先在 Apple 平台完成产品闭环，再逐个平台开发。monorepo 用于集中管理产品规则、协议、测试数据和各端代码，各客户端拥有独立工具链与发布流程。

| 平台 | 技术方向 | 开发顺序 |
|------|------------|----------|
| Apple | Swift 6、SwiftUI、Observation、SwiftData、AVFoundation、URLSession | 首先开发，macOS 验证业务闭环，随后完成 iOS/iPadOS |
| Windows | C#、.NET、WinUI 3、Windows App SDK、SQLite | Apple 稳定后在 M7 单独启动，尚未创建工程 |
| Android | Kotlin、Jetpack Compose、Coroutines/Flow、Room、Media3 | Apple 稳定后单独启动；与 Windows 的先后顺序届时决定 |
| Linux | 暂定 MyGo + Go（`apps/linux-mygo`），Flutter 保留为备选 | 当前 L6（登录、pull/push、墓碑）。实机 Supabase 与安装包后置，不阻塞 macOS MVP |

Apple 内部共享 Swift 业务与基础设施代码。各平台共享版本化协议和测试夹具，分别实现领域逻辑、本地数据库、播放器、下载器和 UI。Apple、Windows 与 Android 无需 KMP、Rust 内核、FFI、Flutter 容器或跨端 UI 框架。

本文取代下列文档中的未来架构与开发顺序：

- `2026-10-22-native-monorepo-design.md`：保留为历史讨论，旧同步 v1、Flutter 长期桌面端、GRDB 和设计生成器前置要求不再自动继承。
- `2026-10-29-apple-macos-native-design.md`：保留为上一版 macOS 提案。
- `../plans/2026-10-29-apple-macos-01-foundation-feed.md`：停止作为执行依据。后续实施计划从本文逐阶段拆解，不复制其中尚未修正的示例代码。

旧 Isar 数据、文件命名、Flutter 的 API/数据库 schema、页面结构、路由、状态管理、HOCON 运行时和历史缺陷均不构成新实现约束。各新客户端按共享契约验收。旧 Flutter 暂停功能开发，保留目录与历史代码供对照。

## 2. 产品范围与交付目标

Apple 首个可用版本包含：

- RSS 地址添加、预览确认、重复订阅处理、取消订阅、重新订阅、显式删除、手动与定时刷新。
- 播客与剧集列表、详情、搜索、收藏、播放历史。
- 播放/暂停、定位、倍速、独立的前后跳过步长、续播、完成标记、睡眠定时器、连续播放。
- 队首/队尾加入、移除和拖拽排序。
- 单集/批量下载、暂停/恢复/取消、自动下载和缓存清理。
- macOS 系统媒体控制、菜单、快捷键、设置；iOS 后台播放、锁屏控制、中断与音频路由处理。
- 辅助功能、简体中文与英语。

macOS 主窗口只保留 SwiftUI `App` 壳。侧栏、工具栏、列表和播放条按设计图用 SwiftUI 自绘，需要改标题栏或红绿灯时用 AppKit，放在 macOS app target。语义颜色与字体跟随系统外观。不提供应用内主题切换、主题设置、自定义配色或主题持久化，不接入 HOCON、设计 token 生成器或品牌主题系统；主题能力不属于 MVP 交付与验收范围。

账号和跨设备同步在本地闭环后实施，是联网版本的独立验收项。OPML、通知、CarPlay、小组件、App Intents、Live Activities 和高级统计放在基础版本之后。

旧 Flutter 用于核对用户操作和边界场景。每项行为先整理为产品规则与用例，经过判断后写入新实现；遇到旧代码缺陷或过时行为，以新规格为准。无需逐行翻译 Dart，也无需复制旧测试中的实现细节。

## 3. 仓库组织与共享边界

以下是目标结构。`windows/`、Android Gradle 工程、`LarkFMDesign`、`api/native-v1/` 和 `parity/` 仍未创建；其余目录已在仓库中。

```text
apps/
  apple/
    LarkFM.xcodeproj
    Apps/
      macOS/                     # 独立 app target、scene、菜单、窗口
      iOS/                       # 独立 app target、音频会话、后台生命周期
    Features/                    # 可复用 SwiftUI 页面和平台专属页面
    Packages/
      LarkFMCore/                # 值类型、业务规则、用例、能力协议
      LarkFMInfrastructure/      # SwiftData、网络、播放器、文件和系统适配
      LarkFMDesign/              # 后续按实际复用需求评估，macOS MVP 不创建
  windows/                       # M7 创建 C# solution
  android/                       # 后续创建 Gradle 工程
  linux-mygo/                    # Linux 暂定实现，当前 L6
  desktop/                       # 暂停开发的旧 Flutter 参考实现
packages/
  contracts/
    feeds/native-v1/             # RSS 规范、输入、期望输出、错误用例
    behavior/native-v1/          # 播放、队列、订阅等纯业务黄金用例
    api/native-v1/               # 联网阶段的 OpenAPI/JSON Schema/示例
    sync/native-v1/              # 联网阶段的冲突与故障语义
    parity/                     # 各平台功能状态与验收记录
  design/                       # 平台无关的品牌语义与资产
  i18n/                         # 稳定语义 key；平台生成资源后续接入
docs/
scripts/                        # 各端命令入口与契约校验
supabase/                       # 联网阶段的新后端 migrations 与本地测试配置
```

Apple 已有独立的 macOS 与 iOS app target，分别管理 bundle ID、entitlements、scene 和生命周期，并引用相同的本地 packages。macOS 是当前产品壳。iOS target 存在，导航仍复用共享 `RootShellView`，M5 之前不把它当成独立壳。

跨平台共享的是：功能定义、实体身份规则、网络协议、错误语义、Feed 夹具、业务黄金用例、品牌资产与文案 key。各端拥有不同的实体类型和持久化 schema，以适合自身平台。

各端 UI 遵循平台交互习惯。macOS 用 SwiftUI 窗口壳，窗口内按设计图自绘，菜单走系统菜单栏。Windows 使用 Fluent/WinUI，Android 使用 Compose/Material 3，Linux 当前使用 MyGo 原生 UI。品牌颜色与内容语义可在各端共用。旧 Flutter 禁用 Material 的约定仅适用于 `apps/desktop`。

macOS MVP 直接使用系统外观，不实施品牌主题或共享配色。Asset Catalog 用于应用图标、内容占位等资源，String Catalog 用于文案；共享设计语义、主题及资源生成器留待后续有明确需求时另行评估，不作为 Apple 启动条件。

## 4. Apple 技术基线

| 领域 | 选型与约束 |
|------|------------|
| 语言 | Swift 6 语言模式、完整并发检查；明确 actor 隔离与 Sendable 边界 |
| UI | SwiftUI 为主；AppKit/UIKit 仅在系统能力或交互需要时通过适配层接入 |
| 状态 | Observation：`@Observable`、`@State`、环境注入；按功能拆分状态 |
| 导航 | **macOS 独立桌面壳**：SwiftUI 窗口壳 + 按设计图自绘的侧栏与内容栏，不用 `NavigationSplitView` 或系统工具栏当主界面；不按 iPad 适配、不用 Catalyst、「为 iPad 设计」或尺寸类把桌面拖成平板；**iOS 与 iPad 可暂共用一套**（iPhone 以 `TabView` + `NavigationStack` 为主，iPad 可在同一套上加分栏），与 macOS 壳分流，只复用业务服务不共用导航壳 |
| 持久化 | SwiftData、VersionedSchema、SchemaMigrationPlan，本地数据库显式配置为不接 CloudKit |
| 并发 | Swift Concurrency、actor、结构化任务、可取消操作；不引入通用响应式框架 |
| 网络 | URLSession；请求/响应与领域值类型分开，网络层可替换为测试实现 |
| RSS | Foundation XMLParser + 独立归一化层；解析不在主 actor 执行 |
| 播放 | AVFoundation/AVPlayer；系统控制使用 MediaPlayer；iOS 单独配置 AVAudioSession |
| 下载 | URLSessionDownloadTask 优先；iOS 按需求使用 background session |
| 配置 | UserDefaults 保存设备偏好；Keychain 保存登录凭证；用户数据进入 SwiftData |
| 测试 | Swift Testing 覆盖包与业务；XCTest/XCUITest 覆盖应用交互和平台生命周期 |

建议暂沿用骨架的最低版本 iOS 17.6 / macOS 14.6。新系统 API 必须做 availability 处理，系统原生视觉随 SDK 与 OS 适配。最低版本是产品覆盖范围决策，可以另行提高；不为旧 Flutter 的 iOS 14/macOS 10.15 下限增加兼容代码。

开发工具链在 M1 固定为能读取当前 `.xcodeproj` 格式的稳定版 Xcode，记录完整版本和 Swift 版本。语言使用 Swift 6 不等于当前工程可由任意 Xcode 16 打开。Package 平台声明与两个 app target 的产品下限一致，锁文件入库。

原生是平台语言、UI 框架和系统服务的选择，不要求永久禁用第三方 Swift Package。首阶段优先系统框架；联网阶段可在适配层采用成熟 SDK，避免自行重写完整认证生命周期。

## 5. Apple 模块与状态流

### 5.1 MVP 两个包与两个应用入口

`LarkFMCore` 依赖 Foundation，保存 Sendable 值类型、身份/归一化规则、播放与队列规则、业务用例，以及仓储/播放器/下载/时钟等能力协议。它不导入 SwiftUI、SwiftData、AVFoundation 或后端 SDK。

`LarkFMInfrastructure` 依赖 Core，实现 SwiftData 仓储、Feed 抓取、XML 解析适配、AVPlayer 引擎、URLSession 下载、Keychain 与后续同步传输。内部按 Persistence、Feeds、Playback、Downloads、Sync、Platforms 分目录；只在平台 API 有差异处使用条件编译。

macOS MVP 只创建 Core 与 Infrastructure 两个 package。页面直接组合系统控件，必要的复用视图先放在 app 内的 Features/Shared。`LarkFMDesign` 作为后续候选模块，有明确跨页面或跨 Apple 客户端复用需求时再提取；不为主题功能预建空包、token 层或主题管理器。

app target 负责依赖装配、Feature 状态、页面、scene、导航与平台生命周期。可复用页面放在 Features，菜单、窗口与音频会话接线归各平台入口。第一阶段无需再拆六七个 Feature package。

```mermaid
flowchart TD
  App[macOS / iOS App 与 SwiftUI Features] --> Core[LarkFMCore 规则与能力协议]
  App --> Infra[LarkFMInfrastructure 具体实现]
  Infra --> Core
  Infra --> Store[SwiftData / 文件 / Keychain]
  Infra --> System[AVFoundation / URLSession / 系统适配]
  Infra --> Backend[后续 native-v1 API]
```

### 5.2 UI 与数据更新

状态流为：用户事件 → FeatureModel → 用例 → 仓储/服务 → 不可变快照 → FeatureModel → View。

- FeatureModel 使用 `@MainActor @Observable`，负责加载/错误/选择/分页等界面状态。
- 列表返回摘要快照与下一页标记；单条状态可以按 ID 订阅变化。仓储写入成功后发布变更事件，FeatureModel 重新查询受影响页面。
- 持久化的 `@Model` 类型保持在 Infrastructure 内；UI 与 Core 不依赖它们，不跨 actor 传递 SwiftData 对象。
- 不建立“所有数据都放在一个 AppState”的全局对象，也不为每个简单子视图建立 ViewModel。
- 相比 UI 直接使用 `@Query`，这里多一层快照映射；换取后台写入、清晰测试边界及后续同步接入能力。

## 6. 持久化与并发边界

### 6.1 模型分组

| 数据 | 建议实体 | 归属 |
|------|----------|------|
| 内容目录 | Feed、Episode、FeedAlias | 本地缓存；由 RSS 更新 |
| 用户资料库 | Subscription、EpisodeState、Favorite、QueueEntry | 本地持久化；联网阶段参与同步 |
| 下载 | DownloadAsset、DownloadJob | 仅当前设备，包含文件位置、任务 ID、传输状态 |
| 同步簿记 | OutboxMutation、SyncCheckpoint | 联网阶段实施，按资料库隔离 |
| 设置 | 设备偏好与未来明确选出的账号偏好 | 设备偏好放 UserDefaults；账号偏好在联网阶段单独定义 |

EpisodeState 是播放位置、完成状态和最近收听时间的唯一权威来源。列表摘要通过查询合成，不在 Episode 上再持久化一份可变的播放投影。下载状态也不放进同步实体。

Subscription 保留订阅与取消订阅状态；刷新内容不改变订阅状态。Favorite 负责收藏状态，QueueEntry 引用剧集身份。取消订阅与删除资料库内容是两个明确操作；删除正在播放或下载的内容必须经过相应服务协调。

### 6.2 SwiftData 写入

- 使用一个受控的持久化写入口，以 `@ModelActor` 或具有专属 ModelContext 的 actor 实现；在后台创建并验证其执行隔离，不能只看到 `actor` 就假定不会阻塞主线程。
- ModelContext 与模型实例不离开所属隔离域；跨域只传 ID 和 Sendable 快照。
- 同一业务变更的多个实体修改在同一保存单元完成。保存失败撤销未提交变化，并向调用方返回失败，不让稍后的 autosave 静默保存半成品。
- 应用层身份去重在同一串行写入口完成。首版不为了尚未采用的 CloudKit 把所有模型字段改成可选；关键字段必须具有有效值。
- SchemaV1 的模型定义按版本冻结。新增版本保留旧类型，使用显式迁移计划；有磁盘持久化和跨版本迁移测试，不以删除数据库应对迁移失败。
- 数据库无法打开时显示恢复界面，允许重试和导出诊断；自动删库或启动 `fatalError` 不作为产品恢复流程。

### 6.3 生命周期与调度

ApplicationServices 持有播放器、下载服务、刷新调度和后续同步服务，其生命周期独立于某个页面。切换侧栏、打开设置或进入后台不销毁业务服务。

刷新按 feed 合并重复请求；手动刷新、启动和定时器共享同一协调器。每项异步工作包含请求代次，取消或过期的结果不得覆盖更新的状态。失败退避、用户手动重试和取消必须区分；用户点击重试可绕过自动退避。

macOS 首版只在应用进程运行期间刷新；关闭窗口与退出应用是不同事件。iOS 后台刷新由系统调度，不承诺每 N 分钟准时运行。定时器仅负责前台计划，后台任务是独立适配器。

## 7. Feed 契约与身份

新契约命名为 `native-v1`，与历史方案中描述的同步 v1 分开。先冻结小而完整的规范和夹具，再写解析器。Apple 是第一个执行者；后续平台实现时接入相同夹具，Flutter 无须接入。

- Feed URL 只接受 HTTP(S)，移除首尾空白和 fragment，规范化 scheme/host/default port，保留路径大小写与有意义的 query。scheme 缺失时补 HTTPS；不擅自把 HTTP 等同 HTTPS。
- FeedKey 来源于规范化 URL 的固定编码和哈希。跨端哈希输入、UTF-8 编码、版本与测试向量必须写入契约；重定向和出版者迁址通过 FeedAlias 处理，不直接改主键。
- 剧集身份限定在 Feed 内，优先采用出版者 GUID；缺失时依次评估稳定 item link、enclosure URL、标题与有效原始发布日期的组合。契约定义可用条件、冲突规则和来源优先级，使用稳定编码派生 key。
- 不以数组序号、抓取时间或本地自增 ID 生成跨设备身份。没有足够稳定信息的条目可在预览标为无法识别，不静默写入会随排序改变的记录。
- 音频签名 URL 变化、GUID 后补、迁址和身份来源升级均需夹具；用已记录的来源别名关联旧身份，匹配有歧义时报告问题，不把收听状态错误合并到另一集。
- iTunes ID 是可选的目录元数据，不是订阅或跨端同步的必要条件；普通 RSS 同样可以使用。

首版支持 RSS 2.0，iTunes 和 Dublin Core 命名空间按 URI 匹配，不依赖固定前缀拼写。校验 RSS/channel 结构，合法 HTML、Atom 或其他 XML 返回明确的 unsupported-feed 错误。

归一化统一：可选字符串缺失为 null，集合缺失为空数组，必需展示字符串缺失为空串；UI 再提供本地化占位。覆盖 item.author、dc:rights、空白字段 fallback、CDATA、嵌套标签、UTF-16、多个 enclosure、错误日期、重复身份与缺封面。无效发布日期保留 null，并单独记录抓取时间，不伪造为新发布剧集。

每个夹具包含 input、meta 和完整 expected 或明确 expected-error；JSON 只包含平台无关字段。时间使用 UTC ISO-8601，时长与进度传输用整数毫秒。XML 禁止外部实体解析，抓取限制响应大小、超时和重定向次数；HTML 简介展示时按允许列表处理链接和内容。

## 8. 播放、队列与下载

### 8.1 播放

PlaybackEngine 用 AVPlayer 执行传输控制；Core 决定播放顺序、续播和睡眠规则。PlaybackController 在主 actor 暴露 UI 状态，命令由一个串行入口执行。

- 每次切集分配播放会话 ID。旧 AVPlayerItem 的回调、异步 seek 和封面加载不得更新新会话。
- seek 完成后应用用户期望的暂停/播放与倍速；缓冲状态与用户主动暂停分开表达。
- 进度按节流周期保存，暂停、跳转、切集和应用生命周期事件补写；退出补写只能尽力执行，崩溃损失窗口由周期保存限制。
- EpisodeState 区分进度、显式完成和当前播放会话。完成阈值是可测试的产品规则；未知/无效时长不参与百分比判定。
- 队列是用户顺序；自动播放候选是另一路径。播完当前集睡眠计时应在取下一集之前拦截自动播放。
- iOS 使用 AVAudioSession 的播放类别和所需后台模式，处理电话中断、拔耳机与蓝牙路由变化；macOS 单独处理休眠、唤醒和系统媒体命令。

队列首版以整数位置和单事务重排实现，用户队列规模有限，优先保证一致性。未来同步以整份队列及 revision 为原子对象；不在首版引入无法处理跨设备冲突的浮点中点排序。

### 8.2 下载

优先使用系统下载任务和流式落盘，不自行实现固定 4 MiB 分块协议。DownloadCoordinator 管理业务状态，平台适配器负责 URLSession delegate 与任务恢复。

- 明确 pending/downloading/paused/failed/completed 状态，暂停、取消和网络失败产生不同结果。
- resume data 作为可失效的传输提示保存。无法恢复时安全地从头下载，不能把两份不同内容拼接。
- 如平台适配需要手写 Range，必须校验 Content-Range、文件长度和资源 validator，使用 If-Range；资源变化、200 或 416 有明确重启/校验策略。
- iOS background session 支持系统接管的传输；启动时重新关联任务。用户强制退出等系统限制不承诺自动恢复；重新打开应用后对账。
- 下载文件用本地 Asset UUID 命名，临时文件完成后原子移动。数据库保存相对路径、大小、validator 和必要校验信息；与音频 URL、旧 Flutter 文件名无关。
- 文件系统与数据库不是一个事务。使用可重试的状态转换和启动对账，覆盖“文件完成但库未保存”“库记录存在但文件丢失”“清理中途失败”。
- 清理避开当前播放和活跃下载，先协调任务，再删除文件并确认数据库状态；失败可恢复和重试。

## 9. 账号与跨平台同步

建议联网阶段采用统一的 Supabase Auth + Postgres + 版本化 API/RPC。Apple 客户端通过原生 Swift SDK 或 URLSession 适配，Windows/Android 通过相同协议接入。客户端协议不能依赖某一种 SDK 的内部类型。后端最终部署和登录方式在该阶段确认，本次不修改远端项目。

CloudKit 不作为产品主同步通道：本项目需要 Windows/Android 与 Apple 共用账号和协议，选择平台无关后端可避免额外维护 Apple 专属同步通道与账号体系。Apple 原生应用仍然可以使用第三方统一后端，原生技术选择不要求后端也采用 Apple 服务。

后端从新契约设计，不维持旧 Flutter 表结构、旧 upsert 冲突键或同步顺序。联网实施前提交 schema、权限策略、API 和可本地启动的测试环境；不直接修改当前远端表来试验。

同步约束：

1. 内容目录由各端 RSS 缓存，跨端传输用户订阅、剧集身份引用、播放状态、收藏与队列；路径、下载状态、设备偏好不上云。用户状态携带足以在另一端解析出同一 Feed/Episode 的身份信息。
2. 本地操作先持久化。联网阶段，用户状态与待发送 mutation 在同一保存单元落盘；mutation 使用独立 UUID，实现幂等重试和删除传播。
3. 按账号隔离资料库、凭证、outbox 和检查点。游客资料库是否导入账号由明确流程决定，不自动把前一个资料库上传到新账号。切换时取消旧任务并拒绝过期回调。
4. 首个同步版本优先采用有版本的完整用户状态快照与幂等 mutation，先证明正确性。快照需要一致读取与体积上限；超限显式失败，不能把截断结果当作完整状态删除本地数据。
5. 不直接复用旧 `lastSyncTime`，不以客户端时钟或未经提交顺序保证的时间戳/序号充当无遗漏游标。确有规模需求时再设计可恢复的增量协议和一致分页。
6. 字段和整份队列都有 revision，服务端按预期版本接受或返回冲突。播放进度不能简单取 max，否则用户主动回听会被覆盖；完成状态、主动回退和多设备同时播放分别定义规则。
7. 重复推送、离线编辑、删除与恢复、版本冲突、账号切换和部分失败必须有黄金用例；该协议未冻结前不宣称跨设备同步可用。

首个联网阶段需要另立 API/同步规格，明确版本冲突时的保留、重放或用户选择策略。本方案确定数据边界和实现顺序，不把尚未定义的同步行为冒充已完成协议。

## 10. 后续平台方案

### 10.1 Windows

Windows 沿用 2026-10-29 的 WinUI 3 方案，待 Apple 客户端稳定后在 M7 单独启动。Windows 与 Android 的先后顺序届时决定。

- C# + .NET + WinUI 3/XAML，Windows App SDK；采用 MVVM，ViewModel 暴露可观察状态和异步命令。
- 目录分为 App/Features、Core、Infrastructure；Core 只依赖 .NET 基础能力，系统适配通过接口注入。
- SQLite 保存本地资料库，Microsoft.Data.Sqlite 起步，显式 migrations；有复杂对象映射需求再评估 ORM。
- Windows 媒体 API 承载播放，系统媒体传输控制承载桌面媒体键和播放信息；具体 API、后台行为、打包与编码格式在 Windows 技术验证阶段确认。
- HttpClient、Windows 文件/凭证 API；MSIX 优先评估。版本、最低系统、下载恢复和签名按实际启动时的稳定工具链验证。
- 执行与 Apple 同一组 native-v1 夹具；不绑定 SwiftData 模型，不从 Flutter 移植 UI。

### 10.2 Android

- Kotlin + Jetpack Compose，ViewModel + StateFlow，Coroutines；采用单向状态流和平台导航。
- Room + SQLite，显式 migrations；本地全文搜索按 Room 支持的 FTS 能力实施，不强行要求三端采用同一种索引技术。
- Media3 ExoPlayer + MediaSessionService 管理播放与系统控制，播放器生命周期独立于 Activity；后续有媒体库浏览需求时评估 MediaLibraryService。
- WorkManager 负责允许延迟执行的持久任务，媒体播放使用独立的媒体前台服务；下载执行方案按当期 Android 后台限制验证。
- OkHttp/Ktor 二选一并固定；kotlinx.serialization；依赖注入按规模采用 Hilt 或手工装配。
- Material 3 遵循 Android 交互与无障碍，品牌 token 定义颜色语义；执行同一组 native-v1 契约。

Windows 与 Android 的具体依赖版本和兼容矩阵在各端启动时确认。两端均在 Apple 客户端稳定后启动。

### 10.3 Linux（暂定 MyGo）

- 目录：`apps/linux-mygo`；壳层使用 [MyGo](https://mygo.run)（优先原生 `ui`），业务在 Go `internal/` 自实现。
- 本地库 SQLite + 显式 migration；凭证走 Linux keyring；播放栈在启动阶段验证后冻结。
- 执行与 Apple 同一组 `native-v1` 夹具；不迁 Flutter Isar 数据，不共享 SwiftData / FFI 内核。
- 账号同步在本地闭环后按统一 Supabase 协议接入（`supabase-go` 或契约 HTTP）。
- Linux 当前沿 MyGo 实现推进，Flutter 保留为备选。分阶段路线与 F01–F14 对照见 [Linux MyGo 功能迁移计划](../plans/2026-11-16_linux_mygo_migration_plan.md)。

## 11. 分阶段执行与验收

| 阶段 | 交付内容 | 退出条件 |
|------|----------|----------|
| M1 Apple 基础 | 两个 app target、Core/Infrastructure 两个 package、Swift 6、依赖装配、版本化本地库 | macOS/iOS 模拟器均可构建；两个空壳可启动；磁盘库可重开 |
| M2 Feed 闭环 | native-v1 Feed 契约、订阅、取消/重订、删除、刷新、分页列表 | 契约用例与仓储测试通过；切换页面不停止调度；并发/取消不污染状态 |
| M3 播放闭环 | macOS 播放、进度、队列、收藏、历史与系统控制 | 连续切集、主动回听、睡眠、退出恢复通过；规则黄金用例通过 |
| M4 本地可用版 | 下载、对账、清理、搜索、业务设置、错误与恢复 UI；使用系统默认外观，不含主题 | 杀进程恢复、损坏/丢失文件、磁盘错误、长列表场景通过；主题不纳入 MVP 验收 |
| M5 iOS/iPadOS | 原生导航、后台音频、锁屏、中断、路由和后台下载适配 | 真机覆盖最低与当前系统；平台生命周期记录齐全；Apple 本地版可验收 |
| M6 联网版 | 新后端/API 规格、账号隔离、同步和冲突规则 | 两个隔离客户端离线/在线/删除/冲突/切账号用例通过；Apple 双设备验证 |
| M7 后续原生端 | Windows 或 Android，按产品优先级逐个开发 | 各自构建与平台验收；相同账号下与 Apple 同步；相同契约全绿 |

M1 起保持 iOS 壳与共享 packages 可构建；业务先在 macOS 验证，iOS/iPad 的页面和系统服务在 M5 补齐。当前聚焦 **macOS 桌面端**；M5 不得为迁就 iPad 而改写 macOS 壳。这是 Apple 平台内的实施顺序：Core/Infrastructure 共享业务，导航与系统生命周期按端独立。

每个阶段只编写足够执行的短计划，列出接口、状态、测试和手工验收。后续平台开始实施时，在根 AGENTS 登记该平台适用的项目规则和验证命令。

## 12. 验证与性能基线

Apple 实施后的建议入口。当前聚焦 macOS：日常交付只 build 当前平台 scheme，默认不必连跑 iOS。

```bash
swift test --package-path apps/apple/Packages/LarkFMCore
swift test --package-path apps/apple/Packages/LarkFMInfrastructure
xcodebuild -project apps/apple/LarkFM.xcodeproj -scheme LarkFM-macOS -destination 'platform=macOS' build
```

触及 iOS 入口或做双端冒烟时再追加 `LarkFM-iOS`。

平台 UI 测试通过 M1 创建的相应 test scheme 执行。SwiftData 测试既覆盖内存库，也覆盖临时磁盘库、真实关系删除、迁移与重启。持久化/播放器/下载/时钟依赖可替换，测试不连接生产后端。

建立 100 档、每档 1,000 集的合成资料库以及大 Feed 样本，记录启动、首屏、分页、搜索、刷新与内存基线；Instruments 检查主线程解析/数据库写入和播放期间卡顿。性能目标在代表性设备实测后冻结，不能以结果条数上限代替性能验证。

未来各端交付门只运行本端构建/测试及共享契约；改协议时验证所有已接入的新客户端。旧 Flutter 不成为新架构的验收依赖。当前仓库的检查规则在正式修改前仍按根 AGENTS 执行，本次方案文档不视为这些命令路由已实现。

## 13. 依据与待定事项

主要技术依据：

- [Apple：SwiftData 的存储配置与模型上下文](https://developer.apple.com/videos/play/wwdc2023/10196/)
- [Apple：ModelActor](https://developer.apple.com/documentation/swiftdata/modelactor)
- [Apple：后台文件下载](https://developer.apple.com/documentation/foundation/downloading-files-in-the-background)
- [Microsoft：WinUI 3](https://learn.microsoft.com/en-us/windows/apps/winui/winui3/)
- [Android：Compose UI 架构](https://developer.android.com/develop/ui/compose/architecture)
- [Android：MediaSessionService 后台播放](https://developer.android.com/media/media3/session/background-playback)
- [Supabase：Auth 与统一用户身份](https://supabase.com/docs/guides/auth)

待后续确认的事项包括最低系统版本、登录方式、联网 API 的精确 schema 与冲突规则、Windows 与 Android 的先后顺序，以及发布渠道。
