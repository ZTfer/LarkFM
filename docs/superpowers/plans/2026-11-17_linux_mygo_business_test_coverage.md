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

- 执行日：2026-11-17
- 交付门：`CGO_ENABLED=0 go test ./...` → **68 passed / 11 packages，退出码 0**；`go tool mygo vet .` → **退出码 0**
- `internal` 语句覆盖：**45.9% → 55.5%**（达标 ≥55%）
- 关键包：`app` 36%→**80.5%**，`feeds` 43%→**75.3%**，`sync` 48%→**52.5%**
- 新增：`services_facade_test.go`、`scheduler_test.go`、`preview_refresh_test.go`；`WithRemote` 注入；`DebounceInterval` 可测覆盖写
- P4（HTTPAuth/PostgREST httptest）未做，仍为可选后置
