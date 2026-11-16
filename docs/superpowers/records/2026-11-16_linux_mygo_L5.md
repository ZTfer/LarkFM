# Linux MyGo L5 验收记录

- 日期：2026-11-16
- 分支：`develop`（实现完成时相对 `origin/develop` 本地超前；本记录对应 L5 代码门）
- 范围：F13 设置/语言/a11y 说明；F14 诊断导出与恢复可见性；打包文档；ListEpisodes 基线

## 命令与退出码

| 命令 | 结果 |
|------|------|
| `cd apps/linux-mygo && CGO_ENABLED=0 go test ./...` | **50 passed**，退出码 `0` |
| `cd apps/linux-mygo && go tool mygo vet .` | 退出码 `0` |

## 已交付

- 设置键：倍速、跳过、自动刷新、新订阅自动下载默认；设置页 UI
- `Engine.SetRate`（MyGo `SetSpeed` + `SetPreservesPitch`）
- 进程内自动刷新 ticker（间隔可关）
- `internal/i18n` 跟随 `LANG`/`LC_MESSAGES`（简中/英语，无应用内切换）
- `ExportDiagnostics` 脱敏写出（无 Feed URL）
- `packaging/README.md`；`TestListEpisodesBaseline1k`

## 已知缺口

- 本机为非 Linux 时不产出可安装 deb/rpm；需 Linux 构建机 / CI 跑 `go tool mygo build`
- Linux GTK 实机开窗、Orca/完整 a11y 审计未做
- MPRIS 完整菜单仍后置；L6 同步未开始
- Flatpak/Snap 不做

## 手工

- 未在本记录中跑 Linux 真机安装；开发机以 `go test` / `mygo vet` 为交付门
