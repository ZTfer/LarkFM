# LarkFM Linux (MyGo)

Linux 桌面客户端试验线：使用 [MyGo](https://mygo.run)（Go 桌面壳 + 原生 UI / 可选 WebView）从零实现，对齐 `packages/contracts` 的 `native-v1` 契约。

当前为**目录骨架**，尚未 `mygo init` / 无可构建 `go.mod`。Apple 本地闭环与联网协议优先；本端不阻塞 macOS MVP。

## 计划结构

```text
apps/linux-mygo/
├── cmd/larkfm/           # 进程入口（mygo.App.Run）
├── internal/
│   ├── app/              # 依赖装配、ApplicationServices 生命周期
│   ├── core/             # 领域值类型、用例、仓储/播放器协议（无 UI / 无第三方 SDK）
│   ├── persistence/      # SQLite schema、migration、仓储实现
│   ├── feeds/            # 抓取、XML 解析、归一化、刷新协调
│   ├── playback/         # 播放引擎适配、进度写入、媒体键
│   ├── downloads/        # 下载队列、对账、清理
│   ├── sync/             # 联网阶段：Auth、outbox、checkpoint（后置）
│   └── platform/         # 路径、keyring、通知、发行版差异
├── ui/                   # MyGo 原生 UI（或后续 Web 窗口）
└── packaging/            # deb/rpm/desktop entry、依赖说明
```

## 建议技术选型

| 领域 | 选型 | 说明 |
|------|------|------|
| 壳 / UI | MyGo `ui`（首版原生 UI） | 不移植 Flutter 页面；系统暗色/强调色跟随 OS |
| 语言 | Go（MyGo 要求的稳定版本，启动时冻结） | 纯 Go 优先；避免无必要 cgo |
| 本地库 | SQLite（如 `modernc.org/sqlite`）+ 显式 migration | 不复用 Isar / SwiftData |
| 网络 | `net/http` | Feed 抓取与后续 API |
| 凭证 | Linux secret service / keyring 适配 | 禁止明文长期存 token |
| 播放 | 启动阶段验证（GStreamer / PipeWire / MyGo audio 等） | 必须覆盖续播、媒体键、休眠 |
| 同步 | `supabase-go` 或契约 HTTP；同步语义自实现 | 协议不能绑死 SDK 内部类型 |
| 契约 | `packages/contracts/feeds|behavior|sync/native-v1` | 与 Apple / 后续端同一组夹具 |

## 边界

- **不做**：从 Flutter `apps/desktop` 迁 Isar 数据、兼容旧 API、复制 HOCON 主题。
- **不做**：宣称与 Apple 资料库二进制互通；只共享契约与账号同步协议（联网阶段）。
- **参考**：Flutter 与 Apple 仅作产品规则与边界场景对照；实现以 `native-v1` 与本端计划为准。
- **启动条件**：建议在 Apple 本地可用版（或至少 E1/M3 规则稳定）之后，再投入完整实现；骨架与计划可先落地。

## 文档

- 功能迁移计划：[Linux MyGo 功能迁移计划](../../docs/superpowers/plans/2026-11-16_linux_mygo_migration_plan.md)
- 产品规则：[MVP 范围](../../docs/superpowers/specs/2026-10-29_mvp_scope.md)
- 架构：[全原生客户端技术方案](../../docs/superpowers/specs/2026-10-29-native-platform-architecture.md)

## 交付门（实现后启用）

改动本目录时，预期命令（版本冻结后写入）：

```bash
# 示例，以实际 go.mod / mygo CLI 为准
go test ./...
go tool mygo build   # 或项目约定的打包命令
```

骨架阶段无构建产物；不要用本目录替代 Apple / Flutter 交付门。
