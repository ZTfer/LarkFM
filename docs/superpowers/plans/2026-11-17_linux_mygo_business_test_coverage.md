# Linux MyGo 业务逻辑测试覆盖计划

- 日期：2026-11-17
- 范围：`apps/linux-mygo` 领域 / 装配层单测（非 GTK 实机、非真 Supabase）
- 基线：`CGO_ENABLED=0 go test ./...` 59 通过；`internal/*` 语句覆盖约 46%
- 目标：把已实现 F01–F14 / L6 业务规则的**可测缺口**补上；整体 `internal` 语句覆盖 ≥ 55%；关键门面路径有回归用例

## 原则

1. 测业务规则与编排，不测 MyGo UI 像素、不测真网关联调。
2. 注入边界：`FakeEngine`、`FakeAuth`、`MockRemote`、`httptest` + Feed 夹具、`WithFetcher` / `WithRemote`。
3. 不引入 10s 防抖实等；调度间隔可测试覆盖写短。
4. 交付门仍为 `CGO_ENABLED=0 go test ./...` + `go tool mygo vet .`。

## 阶段

| 阶段 | 内容 | 验收 |
|------|------|------|
| **P1** Services 门面 | Preview→Confirm→List；Play/Pause；Prefs；Search；Enqueue；Queue/Favorite；Auth SignIn/Out + SyncNow（MockRemote） | `app` 覆盖明显上升；门面主路径有断言 |
| **P2** Sync 调度 | Scheduler SyncNow / onDone / RequestSync（短防抖）/ Start+Stop | `scheduler_test.go` 绿 |
| **P3** Feeds 协调 | Preview 零写入 + AlreadySubscribed；Refresh 并发合并 / 失败 MarkRefreshFailure；RefreshAll 部分失败 | `preview_refresh_test.go` 绿 |
| **P4（可选后置）** | HTTPAuth / PostgREST 用 httptest 契约冒烟；不阻塞本轮 | 单独记录 |

## 非目标（本轮不做）

- `cmd/larkfm` 进程级、托盘/单实例
- MyGo 真音频引擎、MPRIS
- 实机 Supabase / deb 打包
- 拉高到 80%+ 语句覆盖（装配样板与平台分支可后置）

## 执行顺序

P1 → P2 → P3 → 跑交付门并回填覆盖率数字到本文件「结果」节。

## 结果

### 第一轮（P1–P3）
- 交付门：68 passed；`internal` **45.9% → 55.5%**

### 第二轮（P4 全量缺口，2026-11-17）
- 交付门：`CGO_ENABLED=0 go test ./...` → **95 passed / 11 packages，退出码 0**；`go tool mygo vet .` → **退出码 0**
- `internal` 语句覆盖：**→ 70.3%**
- 关键包约：`app` **84%**，`sync` **77%**，`feeds` **76%**，`downloads` **70%**，`core` **67%**，`playback` **61%**，`persistence` **63%**，`platform` **43%**；`ui` ~32%，`cmd` ~12%
- 已补：HTTPAuth / FileSessionStore / KeyringSession(mem) / PostgREST httptest / Scheduler / tombstone / sleep_timer / Transport / cleanup scopes / Pause·Resume / sync_store·library / ListPlayedValidAssets / queue PlayNext / MarkRefreshFailure / Fetcher / MyGoEngine 生命周期 / SignUp·LastSync·refreshAll / UI panes / loadTrayIcon
- **仍难单测（有意残留）**：真 OS 钥串进程（已用 fake exec 覆盖实现路径）；`MyGoEngine.watchCacheLocked` / 部分 progressive 边角；`cmd` 的 `mygo.App.Run`；UI 大量交互分支

### 第三轮（抬高偏弱包，2026-11-17）
- 交付门：`CGO_ENABLED=0 go test ./...` → **106 passed**，退出码 **0**；`go tool mygo vet .` → **0**
- 偏弱包：`platform` 43%→**79%**，`playback` 61%→**72%**，`persistence` 63%→**77%**，`core` 67%→**91%**
- `internal` 合计约 **77%**
- 手段：钥串 CLI 注入、`dataDir` 全 OS 分支、仓储直测、`beep.mp3` 夹具驱动 MyGoEngine、core 辅助函数补齐
