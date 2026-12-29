[English](README.md) | [简体中文](README.zh-CN.md)

# LarkFM

LarkFM 是按平台独立实现的播客客户端，采用 monorepo 组织。当前聚焦 [`apps/apple`](apps/apple) 中使用 Swift + SwiftUI 的 macOS 客户端。Linux 暂定 MyGo + Go，[`apps/linux-mygo`](apps/linux-mygo) 已进入 L6（登录、pull/push、墓碑）。Windows 沿用 C# + .NET + WinUI 3 方案，待 Apple 客户端稳定后启动。Android 计划使用 Kotlin + Jetpack Compose。旧 Flutter 客户端 [`apps/desktop`](apps/desktop) 暂停开发，保留作功能与业务逻辑参考。当前方案见 [全原生客户端技术方案](docs/superpowers/specs/2026-10-29-native-platform-architecture.md)。

## 功能特性

macOS 客户端已实现订阅、播放、队列、下载、资料库搜索和本地持久化，启动时关闭账号同步。Linux 已实现 native-v1 同步流程。下面的列表是产品范围。暂停开发的 Flutter 客户端另有 HOCON 主题。Android 仍为目录骨架，Windows 工程尚未创建。

- **订阅**：通过 RSS 地址订阅并预览、选择剧集；已订阅播客的 Feed 可按设定间隔定时刷新。
- **播放**：后台播放与锁屏控制，支持 0.5×–2.0× 倍速、自定义快进/快退时长、连续播放、睡眠定时和播放队列。
- **离线下载**：单集、批量或按播客下载，支持暂停、恢复、取消与断点续传；可配置自动下载策略，并按类型、播客或保留数量清理缓存。
- **内容管理**：本地内容搜索、收藏、播放历史、搜索历史和已下载列表。
- **云同步**：使用 Supabase 登录后，订阅、播放历史、收藏和播放队列在多设备间增量同步。

## 技术栈

| 客户端 | 技术方向 |
|--------|----------------|
| Apple（当前，先 macOS） | Swift 6、SwiftUI、Observation、SwiftData、AVFoundation、URLSession |
| Linux（暂定） | Go、MyGo、SQLite。Flutter 保留为备选。 |
| Windows（后续） | C#、.NET、WinUI 3、Windows App SDK、SQLite |
| Android（后续） | Kotlin、Jetpack Compose、Coroutines/Flow、Room、Media3 |

各端共享版本化协议与测试夹具，独立实现业务和平台 UI。旧 Flutter 使用 Riverpod 3、Isar、`just_audio`、`audio_service`、Dio、Supabase、AppRouter 和 HOCON 主题；这些选型不约束新客户端。

## 快速开始

- **macOS**。用 Xcode 打开 `apps/apple/LarkFM.xcodeproj`，运行 `LarkFM-macOS` scheme。iOS 有独立 target，M5 适配暂缓。详见 [Apple README](apps/apple/README.md)。
- **Linux**。MyGo 开发命令见 [Linux README](apps/linux-mygo/README.md)。

### 运行旧 Flutter 客户端以对照功能

环境要求：Flutter，Dart SDK `^3.9.2`（桌面客户端）。

在仓库根目录执行：

```bash
# 需要登录 / 云同步时：复制模板并填入 Supabase 凭据
cp .env.example .env

(cd apps/desktop && flutter pub get)
./run.sh
```

`./run.sh` 是根目录转发脚本，实际调用 `apps/desktop/run.sh`。它会读取仓库根目录的 `.env` 并注入 `--dart-define`，默认在当前桌面平台启动。传入平台参数可改为 iOS 或 Android：

```bash
./run.sh ios
./run.sh android
```

iOS / Android 的目标设备取自 `.env` 中的 `iOS_Device_ID` 和 `Android_Device_ID`，可先用 `flutter devices` 查看可用设备。

`./run.sh` 要求 `.env` 存在，缺失时会直接退出。在 `apps/desktop` 下直接执行 `flutter run` 不会读取 `.env`。不配置 Supabase 时有两种做法：原样复制 `.env.example`（占位值会让应用跳过云服务初始化），或直接在 `apps/desktop` 下执行 `flutter run`；本地订阅、播放与下载功能仍可使用。完整说明见 [docs/guides/supabase_setup.md](docs/guides/supabase_setup.md)。

## 项目结构

```text
apps/
├── desktop/          # 暂停开发的旧 Flutter 客户端，供参考
├── apple/            # 原生 iOS/macOS；当前产品面是 macOS
├── android/          # 原生 Android 客户端（目录骨架，无 Gradle 工程）
└── linux-mygo/       # Linux 暂定实现，MyGo + Go，当前 L6
packages/
├── contracts/        # native-v1 的 feed、behavior、sync 文本；api/ 与 parity/ 仍空
├── design/           # 品牌设计语义与资产，生成器按实际需要实施
└── i18n/             # 共享文案 key 与翻译源（第二阶段）
supabase/             # native-v1 云同步表与行级权限
docs/                 # 数据库、同步、下载、主题等专题文档
scripts/              # 含 Apple 合成库基线脚本

apps/desktop/lib/
├── core/             # 路由、主题、认证、同步、刷新调度与日志等基础能力
├── data/             # Isar 数据库、数据源、模型、仓储实现、下载与 RSS 服务
├── domain/           # 实体、仓储接口与用例
├── presentation/     # 页面、通用组件与 Riverpod providers
├── src/              # 窗口工具的条件实现（原生与不支持平台）
├── main.dart         # 应用入口与多窗口启动分发
├── multi_window.dart
└── window_utils.dart
apps/desktop/assets/themes/  # colors.conf / typography.conf / styles.conf
apps/desktop/test/           # 单元测试、Widget 测试与数据源测试
apps/desktop/integration/    # 远端同步集成测试
```

修改 Isar Collection 定义后，需要在桌面工程中重新生成代码：

```bash
(cd apps/desktop && dart run build_runner build --delete-conflicting-outputs)
```

## 文档

- [AGENTS.md](AGENTS.md)：编码约定、架构规范与完整文档索引，所有开发者和 AI agent 的根级入口
- [apps/desktop/README.md](apps/desktop/README.md)：运行旧 Flutter 客户端的命令
- [apps/apple/README.md](apps/apple/README.md) / [apps/linux-mygo/README.md](apps/linux-mygo/README.md) / [apps/android/README.md](apps/android/README.md)：各原生客户端与当前阶段
- [docs/README.md](docs/README.md)：按任务组织的完整文档索引
- [docs/reference/database.md](docs/reference/database.md)：Isar Collection 定义、关联关系与代码生成
- [docs/guides/supabase_setup.md](docs/guides/supabase_setup.md)：Supabase 凭据配置与初始化排查
- [docs/debugging/sync_debug_guide.md](docs/debugging/sync_debug_guide.md)：云同步触发条件、日志与排查路径
- [docs/guides/audio_download_usage.md](docs/guides/audio_download_usage.md)：下载与缓存清理 API
- [docs/theme/overview.md](docs/theme/overview.md)：HOCON 主题系统的加载流程与使用方式
- [docs/reference/platform_permissions.md](docs/reference/platform_permissions.md)：各平台权限、沙盒与文件访问说明
- [docs/superpowers/specs/2026-10-29-native-platform-architecture.md](docs/superpowers/specs/2026-10-29-native-platform-architecture.md)：平台选型、共享契约与交付阶段
- MVP 开发文档：[范围与产品规则](docs/superpowers/specs/2026-10-29_mvp_scope.md)、[分阶段交付计划](docs/superpowers/plans/2026-10-29_mvp_delivery_plan.md)、[验收清单](docs/superpowers/specs/2026-10-29_mvp_acceptance.md)。范围规则仍然有效。验收是否通过以清单中的记录为准，不因代码存在而视为已验收。
- [docs/superpowers/specs/2026-10-27-rename-plan.md](docs/superpowers/specs/2026-10-27-rename-plan.md)：项目改名记录与有意冻结的存储标识符

## 交付前检查

按本次改动的目录选择交付门。同一次改了多端，对应的门都要跑。

Apple（`apps/apple/`），当前聚焦 macOS：

```bash
swift test --package-path apps/apple/Packages/LarkFMCore
swift test --package-path apps/apple/Packages/LarkFMInfrastructure
xcodebuild -project apps/apple/LarkFM.xcodeproj -scheme LarkFM-macOS -destination 'platform=macOS' build
```

Flutter 参考实现（`apps/desktop/`）：

```bash
cd apps/desktop
flutter analyze   # 末行 No issues found!
flutter test      # 末行 All tests passed!
```

Linux MyGo（`apps/linux-mygo/`）：

```bash
cd apps/linux-mygo
CGO_ENABLED=0 go test ./...
go tool mygo vet .
```

通过标准：`swift test` 与 `go test` 退出码 `0`；`xcodebuild` 末行 `** BUILD SUCCEEDED **`；Flutter 末行与上面一致。Flutter 里已有的 skipped 不阻断，但新增 skip 要写明原因。

Agent 交付总结要记下命令、关键结果行和退出码。详见 [AGENTS.md](AGENTS.md#交付前检查)。

### CI 策略

本项目当前**未接入托管 CI**（无 GitHub Actions / GitLab CI 流水线）。交付验收是改动路径对应的本地门。

该取舍为有意保留：项目处于早期迭代阶段，测试套件与多平台构建矩阵尚未完全稳定，强制 CI 门会引入过高维护成本。如未来接入 CI，最小流水线应按路径分别调用 Flutter、Apple 与 Linux 命令。

## 开源协议

LarkFM 采用 [Mozilla Public License 2.0 (MPL-2.0)](LICENSE) 开源。

`supabase/` 下的云同步后端采用 [AGPL-3.0](supabase/LICENSE) 开源。

### 品牌与商标说明

`LarkFM` / `Lark FM` 名称、徽标、应用图标及相关品牌资产不在开源协议授权范围内，所有权利由作者保留。再分发修改或未修改的构建产物时，必须使用不同的名称和图标。
