# LarkFM Linux (MyGo)

Linux 桌面客户端试验线：使用 [MyGo](https://mygo.run)（Go 桌面壳 + 原生 UI）从零实现，对齐 `packages/contracts` 的 `native-v1` 契约。

当前阶段：**E1 最早体验**（L2 Feed + 最小播放/进度持久化/重启续播暂停位）。可在 macOS 上开发与开窗；Linux 实机与 deb/rpm 分发后置验证。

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
│   ├── downloads/        # 下载（L4）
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
| 播放 | MyGo `audio`（mp3/vorbis；E1） | 媒体键/休眠/队列 → L3；大文件流式 → L4 |
| 同步 | `supabase-go` 或契约 HTTP（L6） | 语义自实现 |
| 契约 | `packages/contracts/**/native-v1` | 与 Apple 同一组夹具 |

## 边界

- **不做**：Flutter Isar 数据搬家、旧 API 兼容、HOCON 主题。
- **不做**：与 Apple 二进制库互通；只共享契约与（日后）账号同步。
- **参考**：`apps/desktop` / `apps/apple` 仅作产品规则对照。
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
