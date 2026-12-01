# AGENTS.md

LarkFM 是全原生播客客户端 monorepo。Apple 从零开发，当前聚焦 macOS：双 target、`LarkFMCore` 与 `LarkFMInfrastructure`，订阅、刷新、播放、队列、下载、搜索和 OPML 已在包内；macOS 启动默认关闭账号与同步。iOS 有独立 target，目前只显示占位页，M5 暂缓。后续 Windows 使用 C# + WinUI 3、Android 使用 Kotlin + Jetpack Compose。Linux 试验线位于 `apps/linux-mygo`（MyGo + Go，当前 L6：登录、pull/push、墓碑；见该目录 README）。现有 Flutter 位于 `apps/desktop`，仅作功能与业务逻辑参考。Android 仍为目录骨架，Windows 工程尚未创建。共享契约位于 `packages/contracts`（feed、behavior、sync 的 native-v1 已有文本与用例；同步 Data API 由 sync/native-v1 与 SQL 迁移定义，其他 API 与平台差异矩阵待定）。`supabase/migrations/` 提供 native-v1 同步数据库和 RLS。本文件是 agent 的根级入口，提供项目约定与领域文档的路由索引。

当前架构入口：[全原生客户端技术方案](docs/superpowers/specs/2026-10-29-native-platform-architecture.md)。不要求迁移 Isar 数据、兼容旧接口或让 Flutter 执行新契约。下文 Flutter/Dart 的 Riverpod、Isar、AppRouter、HOCON 与 UI 规则仅适用于旧 Flutter 代码；Apple 原生遵循 [`.agents/rules/ai-rules-for-apple-swift.md`](.agents/rules/ai-rules-for-apple-swift.md)。交付检查按变更路径分流：改 `apps/desktop` 跑 Flutter 门，改 `apps/apple` 跑原生命令（当前聚焦 macOS，只 build 对应平台 scheme），改 `apps/linux-mygo` 跑 Linux MyGo 门（见下文）。

> 本文件是所有 AI agent 工具的统一入口（AGENTS.md 标准）。`CLAUDE.md` / `GEMINI.md` / `.windsurfrules` 均为指向本文件的 symlink，请勿单独编辑它们。

## 仓库布局

```text
apps/
├── desktop/       # 旧 Flutter 参考实现：lib/、test/、assets/、platform targets
├── apple/         # 原生 iOS/macOS：双 target；业务在两包，当前产品面是 macOS
├── android/       # 原生 Android 客户端（目录骨架，无 Gradle）
└── linux-mygo/    # Linux 桌面试验线：MyGo + Go，当前 L6
packages/
├── contracts/  # native-v1 feed / behavior / sync；api 与 parity 仍空
├── design/     # 品牌设计语义与资产（生成器后续按实际需要实施）
└── i18n/       # 共享文案 key 与翻译源（第二阶段）
supabase/       # native-v1 同步表与 RLS 迁移
docs/           # 领域文档与调试手册
scripts/        # 含 Apple 合成库基线脚本
```

各端独立构建，根目录不参与编译。除特别说明外，本文的 Flutter/Dart 约定适用于 `apps/desktop`；原生端的编码约定随各端实现补充。

## 项目约定

项目编码约定以 `.agents/rules/` 为 canonical 内容源，agent 在修改代码前应先读取以下规则：

| 规则文件 | 适用场景 |
|----------|----------|
| [`.agents/rules/ai-rules-for-apple-swift.md`](.agents/rules/ai-rules-for-apple-swift.md) | Apple 原生：Core/Infrastructure 包边界、SwiftData 写入与恢复、SwiftUI+Observation、Swift 6 并发、原生命令验收 |
| [`.agents/rules/ai-rules-for-flutter-and-dart.md`](.agents/rules/ai-rules-for-flutter-and-dart.md) | Flutter/Dart 编码规范：分层架构（Pres/Domain/Data）、Riverpod 状态管理、自定义 AppRouter 导航、Isar 数据访问、`json_serializable` 序列化、自定义主题系统（禁用 Material Design）、命名约定与 SOLID 原则 |
| [`.agents/rules/cross-platform-compatibility.md`](.agents/rules/cross-platform-compatibility.md) | 跨平台兼容性：文件名非法字符（Windows）、路径长度限制、换行符统一（LF）、大小写敏感差异、IDE 临时文件 gitignore、Flutter 多平台构建命令 |
| [`.agents/rules/settings_storage_rules.md`](.agents/rules/settings_storage_rules.md) | 设置存储策略（旧 Flutter）：普通设置持久化到 Isar 的 `AppSettingsModel`、`shared_preferences` 仅用于旧设置迁移与同步簿记、`flutter_secure_storage` 存敏感凭证、Riverpod 状态管理集成模式、自动下载策略枚举 |

## 关键约束速查

以下为三份规则文件的关键约束摘要，完整细节以 `.agents/rules/` 原文为准（canonical）：

- **设置存储策略**：普通设置（播放/下载/刷新/睡眠定时器等）持久化在 Isar 的 `AppSettingsModel`（单例 `id=0`）；`shared_preferences` 只用于旧版设置的一次性迁移、云同步的 `lastSyncTime` 与墓碑等簿记；主题跟随系统亮度，不持久化主题设置。敏感凭证（Auth Token、密码、API Key）必须用 `flutter_secure_storage`（iOS Keychain / Android Keystore），严禁明文长期存入 `shared_preferences`。
- **状态管理**：全应用使用 Riverpod，根部包裹 `ProviderScope`；设置项必须接入 Notifier + Provider 模式使 UI 实时响应变化，UI 内 `ref.watch` 读状态、`ref.read(xxx.notifier)` 改状态。
- **导航**：统一使用项目自定义 `AppRouter`（`AppRouter.navigateTo(context, AppRoutes.xxx, arguments: ...)`），不使用 go_router 等第三方路由。
- **架构与命名**：Presentation / Domain / Data 分层，遵循 SOLID；类 `PascalCase`、成员 `camelCase`、文件 `snake_case`。
- **数据与序列化**：本地存储用 Isar；API 数据用 `json_serializable`（`FieldRename.snake`）。
- **UI**：自定义设计系统与 HOCON 主题（见 `docs/theme/`），禁用 Material Design（不用 `MaterialApp`/`ThemeData`/`ColorScheme`）。
- **跨平台兼容**：文件名禁止 `: * ? " < > |`，统一 LF 换行，路径 ≤ 260 字符，注意 Linux 大小写敏感差异。

## 项目文档索引

`docs/` 目录存放领域文档与调试手册；完整导航见 [docs/README.md](docs/README.md)。按场景直达对应文档：

### 数据库

| 文档 | 适用场景 |
|------|----------|
| [docs/reference/database.md](docs/reference/database.md) | 需要理解本地数据层时查阅：Isar 数据库初始化、7 个 Collection（Podcast/Episode/Favorite/Queue/PlayHistory/SearchHistory/AppSettings）的字段定义与索引、ER 关联关系、Fallback 关联机制（guid/iTunesId 优先级）、`build_runner` 代码生成命令、Isar Inspector 使用、事务与软删除最佳实践 |

### Supabase 配置

| 文档 | 适用场景 |
|------|----------|
| [docs/guides/supabase_setup.md](docs/guides/supabase_setup.md) | 需要配置或排查云同步时查阅：`SUPABASE_URL` 与 `SUPABASE_ANON_KEY` 的编译期配置（根目录 `run.sh` 转发到 `apps/desktop/run.sh`，读取仓库根 `.env` 后注入 `--dart-define`，或直接传参）、占位符判定与初始化跳过行为、凭据获取步骤、安全注意事项（`.env` 不入库、不要分发 `service_role`）、Riverpod Provider 用法、初始化失败排查 |

### 云同步调试

| 文档 | 适用场景 |
|------|----------|
| [docs/debugging/sync_debug_guide.md](docs/debugging/sync_debug_guide.md) | 云同步不生效或出错时查阅：同步前置条件（`canSync`）与触发时机（登录即同步/5 分钟周期/播放行为触发 10 秒防抖/手动）、`[SYNC]` 日志标识与成功/部分失败/失败序列、同步步骤名速查、pull 失败中止全轮与 push 步骤单独容错的差异、同步未发生/步骤失败/远端读写失败/删除未传播/强制全量排查路径、`lastSyncTime` 与墓碑的 `shared_preferences` 存储键 |

### 平台权限

| 文档 | 适用场景 |
|------|----------|
| [docs/reference/platform_permissions.md](docs/reference/platform_permissions.md) | 需要处理文件访问或打包配置时查阅：iOS（Info.plist）、macOS（DebugProfile/Release Entitlements）、Android（AndroidManifest）、Linux（Snap/Flatpak）、Windows 五平台的沙盒与权限现状、`getApplicationSupportDirectory()` 各平台返回路径、访问沙盒外文件时需添加的权限声明 |

### 下载调试手册

| 文档 | 适用场景 |
|------|----------|
| [docs/guides/audio_download_usage.md](docs/guides/audio_download_usage.md) | 需要调用下载 API 或缓存清理时查阅：`AudioDownloadService` 单个/批量/按播客下载方法、队列状态查询、暂停/恢复/取消控制、下载状态与进度 Stream 监听、`CacheCleanupService` 清理 API（按类型/按播客/保留最近 N 集，需手动调用；`autoCleanupIfNeeded` 当前未接入定时调度）、文件存储位置与稳定 UUID 命名规则 |
| [docs/debugging/download_debug_guide.md](docs/debugging/download_debug_guide.md) | 下载功能出错或需检索文件日志时查阅：文件日志位置与读取方式（各平台路径、行格式、tail/grep 检索）、emoji 日志标识符速查表、订阅自动下载与单个下载的当前日志序列、找不到文件/下载失败/数据库未更新/自动下载未触发排查路径、DevTools 与命令行调试方法、文件系统检查命令 |
| [docs/debugging/download_queue_debug.md](docs/debugging/download_queue_debug.md) | 下载队列不执行时查阅：队列处理缺失日志的根因分析、`_processQueue()` 调用链排查、`canStartNewDownload`/`dequeue`/`maxConcurrent` 状态诊断、episode 未找到/立即失败的处理、手动测试代码片段、macOS 容器路径诊断命令 |
| [docs/reference/uuid_filename_guide.md](docs/reference/uuid_filename_guide.md) | 涉及下载文件命名时查阅：由 SHA-256 派生的稳定 UUID 形态文件名（替代 `episodeId`）、`downloadedPath` 相对路径存储格式、命名算法实现、旧 episode-ID 文件的兼容方式、安全与隐私考量、Isar Inspector 验证方法 |

### 主题架构文档

| 文档 | 适用场景 |
|------|----------|
| [docs/theme/overview.md](docs/theme/overview.md) | 需要理解主题系统全貌时查阅：HOCON 驱动的设计原则、亮色/暗色双调色板、编译时常量 vs 运行时解析双模式、文件结构（`apps/desktop/assets/themes/*.conf` 与 `apps/desktop/lib/core/theme/`）、`AppTheme` 统一访问入口、为什么不用 Material `ThemeData` |
| [docs/theme/colors.md](docs/theme/colors.md) | 需要使用或扩展颜色时查阅：`colors.conf` HOCON 配置语法、`#AARRGGBB` 格式说明、6 大调色板分类表（brand/background/gray/label/overlay）、`AppColors` 类的 const 常量与命名规则、直接使用/`AppThemeData`/`AppThemeConfig` 三种使用方式、添加新颜色的完整步骤 |
| [docs/theme/typography.md](docs/theme/typography.md) | 需要使用或扩展文字样式时查阅：`typography.conf` HOCON 配置语法、desktop/tablet/mobile 响应式变体、`AppTextStyles` 样式速查表（h1-h3/bodyLarge-Medium-Small/caption1/caption2/button）、`fontFamilyFallback` 的全局注入、直接使用/`AppThemeData`/`copyWith` 三种使用方式、添加新文字样式的完整步骤 |

### 重构设计

| 文档 | 适用场景 |
|------|----------|
| [docs/superpowers/specs/2026-10-29-native-platform-architecture.md](docs/superpowers/specs/2026-10-29-native-platform-architecture.md) | 当前架构：Apple 从零开发、SwiftUI/SwiftData、Windows C#/WinUI 3、Android Kotlin/Compose、native-v1 共享契约与交付阶段 |
| [docs/superpowers/specs/2026-10-29_mvp_scope.md](docs/superpowers/specs/2026-10-29_mvp_scope.md) | macOS MVP 范围与 F01–F14 产品规则：订阅、播放、队列、资料库、下载、默认参数、恢复与后置功能 |
| [docs/superpowers/plans/2026-10-29_mvp_delivery_plan.md](docs/superpowers/plans/2026-10-29_mvp_delivery_plan.md) | MVP 分阶段计划：M1–M4、最早体验切片 E1、近期任务、风险、估算与实际检查入口 |
| [docs/superpowers/plans/2026-11-16_m5_ios_ipados_adaptation.md](docs/superpowers/plans/2026-11-16_m5_ios_ipados_adaptation.md) | M5 iOS/iPadOS 本地适配短计划（暂缓；macOS 独立桌面壳，iOS/iPad 暂共用；导航/音频/后台下载/真机清单） |
| [docs/superpowers/plans/2026-11-16_linux_mygo_migration_plan.md](docs/superpowers/plans/2026-11-16_linux_mygo_migration_plan.md) | Linux MyGo 试验线：F01–F14 对照、L0–L6 阶段、与 Flutter/Apple 边界、不迁 Isar |
| [docs/superpowers/specs/2026-10-29_mvp_acceptance.md](docs/superpowers/specs/2026-10-29_mvp_acceptance.md) | MVP 验收：A01–A45、需求覆盖、故障与平台场景、发布条件和记录模板；用例初始均为待执行 |
| [docs/superpowers/specs/2026-10-22-native-monorepo-design.md](docs/superpowers/specs/2026-10-22-native-monorepo-design.md) | 历史 monorepo 提案，未来架构与开发顺序已取代；仅供讨论背景参考 |
| [docs/superpowers/specs/2026-10-27-rename-plan.md](docs/superpowers/specs/2026-10-27-rename-plan.md) | 项目改名记录（已执行，采用 LarkFM）：与 abue-ammar/tinycast 的碰撞分析、候选名称核查、执行步骤与存储标识符冻结策略 |

## 交付前检查

按**本次会话真实改动路径**选择交付门；同会话改了多端则对应门都要跑。agent 在宣告完成前必须实跑并记录关键结果行与退出码。

### A. Apple 原生（改动 `apps/apple/` 或相关原约定）

当前开发聚焦 **macOS**。一次交付只 build **本次聚焦的平台 scheme**，默认只跑 `LarkFM-macOS`；不要默认连跑 iOS。

```bash
swift test --package-path apps/apple/Packages/LarkFMCore
swift test --package-path apps/apple/Packages/LarkFMInfrastructure
xcodebuild -project apps/apple/LarkFM.xcodeproj -scheme LarkFM-macOS -destination 'platform=macOS' build
```

仅当本次改动触及 iOS 入口（`Apps/iOS/`、iOS entitlements/Info.plist、或明确做 M5 / 双端冒烟）时，再追加：

```bash
xcodebuild -project apps/apple/LarkFM.xcodeproj -scheme LarkFM-iOS -destination 'generic/platform=iOS Simulator' build
```

- 预期：`swift test` 全部通过；所跑 `xcodebuild` 末行 `** BUILD SUCCEEDED **`，退出码 `0`
- 详细说明见 [apps/apple/README.md](apps/apple/README.md) 与 [`.agents/rules/ai-rules-for-apple-swift.md`](.agents/rules/ai-rules-for-apple-swift.md)

### B. 旧 Flutter（改动 `apps/desktop/`）

```bash
cd apps/desktop
flutter analyze   # 末行 No issues found!，退出码 0
flutter test       # 末行 All tests passed!，退出码 0
```

- skipped 用例（汇总行 `~N`）不阻塞，但须在交付总结注明数量；本次新增 skip 须说明原因
- 未改动 `apps/desktop/` 的纯原生会话**不必**跑本门

### C. Linux MyGo（改动 `apps/linux-mygo/`）

```bash
cd apps/linux-mygo
CGO_ENABLED=0 go test ./...
go tool mygo vet .
```

- 预期：`go test` 全部通过，退出码 `0`；`mygo vet` 无问题，退出码 `0`
- 详细说明见 [apps/linux-mygo/README.md](apps/linux-mygo/README.md)；Linux 实机开窗与 deb/rpm 可后置，不阻塞本机（含 macOS）开发门
- 未改动 `apps/linux-mygo/` 的会话**不必**跑本门

**交付总结必须记录**：所跑命令的关键结果行与退出码。任一未通过时先修复并重跑；无法修复则粘贴失败输出并标注交付门未通过。

> 人类开发者入口见 [README.md](README.md#交付前检查)。

### CI 策略

本项目当前**未接入托管 CI**（无 GitHub Actions / GitLab CI 流水线），交付验收以开发者本地手动执行对应交付门为准。

该取舍为有意保留：项目处于早期迭代阶段，测试套件与多平台构建矩阵尚未完全稳定，强制 CI 门会引入过高维护成本。如未来接入 CI，最小流水线应按路径分别调用 Flutter 与原生命令。
