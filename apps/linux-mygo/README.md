# LarkFM Linux (MyGo)

Linux 桌面客户端试验线：使用 [MyGo](https://mygo.run)（Go 桌面壳 + 原生 UI）从零实现，对齐 `packages/contracts` 的 `native-v1` 契约。

当前阶段：**L5 收口**（L4 + 设置页、倍速/跳过/自动刷新、跟随系统语言的简中/英语壳文案、诊断导出、打包说明与验收记录）。可在 macOS 上开发与开窗；Linux GTK 实机与 deb/rpm 在 Linux 构建机验证。

## 工具链（已冻结）

| 项 | 版本 |
|----|------|
| Go | 1.27.4+（与 `go.mod` 一致） |
| MyGo | v0.9.1（`tool` + `require`） |
| SQLite | `modernc.org/sqlite`（纯 Go，见 `go.mod`） |
| UI | MyGo native `ui`（无 Bun / WebView 前端） |
| 模块路径 | `github.com/ZTfer/LarkFM/apps/linux-mygo` |
| Bundle ID | `studio.mellowbit.larkfm`（`mygo.json`） |
| 默认库路径 | Linux：`$XDG_DATA_HOME/LarkFM/library.sqlite`；macOS 开发：`~/Library/Application Support/LarkFM/library.sqlite` |

```bash
cd apps/linux-mygo
go test ./...
go tool mygo vet .
go tool mygo dev      # 开发热重载（本机开窗）
go tool mygo build    # 打包到 build/
```

Linux 运行时依赖：原生 UI 需 **GTK 3**；当前未使用 WebView，不必装 WebKitGTK。

## 计划结构

```text
apps/linux-mygo/
├── cmd/larkfm/           # 进程入口（mygo.App.Run）
├── internal/
│   ├── app/              # 依赖装配、ApplicationServices 生命周期
│   ├── core/             # 领域值类型、用例、能力协议（无 UI / SDK）
│   ├── persistence/      # SQLite（L1+）
│   ├── feeds/            # 抓取与解析（L2+）
│   ├── playback/         # 播放（E1 最小；L3 队列/睡眠）
│   ├── downloads/        # 下载队列 / 对账 / 清理（L4）
│   ├── sync/             # 联网同步（L6）
│   └── platform/         # 路径、keyring、发行版差异
├── ui/                   # MyGo 原生 UI
├── packaging/            # deb/rpm 说明
├── resources/icon.png
├── mygo.json
├── go.mod
└── go.sum
```

## 建议技术选型

| 领域 | 选型 | 说明 |
|------|------|------|
| 壳 / UI | MyGo `ui` | 不移植 Flutter 页面；跟随系统外观 |
| 本地库 | SQLite + 显式 migration（L1） | 不复用 Isar / SwiftData |
| 网络 | `net/http` | Feed 与后续 API |
| 凭证 | Linux keyring（L6） | 禁止明文长期存 token |
| 播放 | MyGo `audio`（mp3/vorbis/aac/mp4/flac） | 边下边播 + 异步 Load/OnEnd + 队列预取 + 播放缓存；托盘/单实例；离线文件优先 LocalPath |
| 下载 | `internal/downloads` | 并发 2；`sha256(feed|episode).audio`；刷新差集自动下载；清理保护当前播放 |
| 同步 | `supabase-go` 或契约 HTTP（L6） | 语义自实现 |
| 契约 | `packages/contracts/**/native-v1` | 与 Apple 同一组夹具 |

## 播放栈参考（MyGo）

L3+ 音频引擎与桌面集成可对照官方示例播放器 [egoist/mygo-music](https://github.com/egoist/mygo-music)（AGPL-3.0：**只学模式，禁止逐行移植**）。产品规则与续播语义仍以 `packages/contracts` + MVP 为准，不以该仓库的音乐/插件域为准。

优先对照其 `internal/player/`：

| 模式 | 文件/API | 对应我们 |
|------|----------|----------|
| 主线程命令 + 后台加载 `post` 回主线程 | `player.go` `New` / `load*` | L3 队列切集不卡 UI |
| 媒体键 / Control Center | `mygo.NowPlaying.OnCommand` + `Set` / `SetPlayback` | F12′ |
| 队列顺序与 shuffle 分离 | `queue` + `order` + `at` | F06 |
| 边下边播 / seek 等待未到字节 | `stream.go` 模式 | **已落地**：`progressiveSource` + 缓冲提示 |
| 异步 Load + gen / OnEnd | `player.go` `loadSkipping` | **已落地**：`Controller.Play` 后台加载；`OnEnd` 切下一集 |
| 下一集预取 | `ahead.go` | **已落地**：`Engine.Warm` + 队列 PeekFront |
| 媒体键 / Control Center | `NowPlaying` | **已落地**：元数据/封面/Previous（>3s 回开头） |
| 单实例 / 托盘 / 关窗隐藏 | `app.Run` | **已落地**：`cmd/larkfm` |
| 暂停/seek 淡入淡出 | `fade.go` | 不做（非 MVP） |
| 会话恢复 | Session restore | EpisodeState 续播；整段队列 session 后置 |

HTTP enclosure 经 `progressiveSource` 边下边播，完整体可写入 `playback-cache`；`Engine` 可替换，业务在 `playback.Controller`。

## 边界

- **不做**：Flutter Isar 数据搬家、旧 API 兼容、HOCON 主题。
- **不做**：与 Apple 二进制库互通；只共享契约与（日后）账号同步。
- **不做**：移植 mygo-music 的插件系统、歌词舞台、响度归一化等音乐产品层。
- **参考**：`apps/desktop` / `apps/apple` 作产品规则对照；[egoist/mygo-music](https://github.com/egoist/mygo-music) 作 MyGo 播放/桌面集成模式对照。
- **优先级**：不阻塞 Apple MVP；Linux 实机验收可后置。

## 文档

- 功能迁移计划：[Linux MyGo 功能迁移计划](../../docs/superpowers/plans/2026-11-16_linux_mygo_migration_plan.md)
- 产品规则：[MVP 范围](../../docs/superpowers/specs/2026-10-29_mvp_scope.md)
- 架构：[全原生客户端技术方案](../../docs/superpowers/specs/2026-10-29-native-platform-architecture.md)

## 交付门

改动本目录时，在宣告完成前实跑：

```bash
cd apps/linux-mygo
CGO_ENABLED=0 go test ./...
go tool mygo vet .
```

预期：`go test` 全部通过（退出码 0）。`mygo build` / Linux 开窗在具备 GTK 的机器上验证；macOS 上 `mygo build` 产出的是 macOS 包，用于开发机冒烟，不替代 Linux 验收。
