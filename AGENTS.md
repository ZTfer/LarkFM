优先原生客户端。当前聚焦 macOS，iOS 适配暂缓。除非任务明确要求，保留旧存储标识。

`CLAUDE.md`、`GEMINI.md`、`.windsurfrules` 必须保持为指向本文件的符号链接。细则见 [docs/agents/README.md](docs/agents/README.md)。

## 五角色分工

- **主管 Agent**：只拆任务、预检敏感路径、派工、执行预算与重试、写晨报。不改产品代码，不合并。见 [主管手册](docs/agents/roles/supervisor.md)。
- **开发 Agent**：在独立 `git worktree` 中，从 `develop` 拉出 `agent/<task>` 分支改代码。见 [开发手册](docs/agents/roles/developer.md)。
- **测试 Agent**：跑真实测试和 `python3 scripts/check.py`。不得为了变绿去改产品代码。见 [测试手册](docs/agents/roles/tester.md)。
- **验收 Agent**：按验收标准逐条核对。UI 或交互改动必须有录屏。见 [验收手册](docs/agents/roles/verifier.md)。
- **维护 Agent**：把重复失败写成回归测试、`scripts/check.py` 规则或长期记忆。见 [维护手册](docs/agents/roles/maintainer.md)。

## 证据门禁

每项任务必须把真实命令输出和退出码写入 `.agent-runs/`（已加入 `.gitignore`），并在 PR 中摘要。没有证据不得宣称通过。

UI 或交互改动必须录屏：macOS 使用 `screencapture -v`。若日后恢复 iOS，使用 `xcrun simctl io booted recordVideo`。

## 人工审批

未经人类明确确认，禁止：

- 合并到 `main`，或直接推送到 `main` / `develop`
- 修改登录、认证、账号路径，包括：
  - `apps/apple/Packages/LarkFMInfrastructure/Sources/LarkFMInfrastructure/Sync/AuthClient.swift`
  - `apps/apple/Packages/LarkFMInfrastructure/Sources/LarkFMInfrastructure/Sync/KeychainSessionStore.swift`
  - `apps/apple/Packages/LarkFMInfrastructure/Sources/LarkFMInfrastructure/Sync/InMemoryAuthSessionStore.swift`
  - `apps/apple/Packages/LarkFMInfrastructure/Sources/LarkFMInfrastructure/Sync/SupabaseConfig.swift`
  - `apps/apple/Packages/LarkFMInfrastructure/Sources/LarkFMInfrastructure/Application/ApplicationServices.swift` 中的登录、退出与 `cloudAccountsEnabled`
  - `apps/apple/Apps/macOS/LarkFMApp.swift`
  - `apps/apple/Features/Settings/SettingsView.swift` 账号区
  - `apps/apple/Apps/macOS/LarkFM.entitlements`
  - `apps/linux-mygo/internal/sync/auth.go`
  - `apps/linux-mygo/internal/sync/keyring_session.go`
  - `apps/linux-mygo/internal/sync/config.go`
  - `apps/linux-mygo/internal/platform/keyring.go`
  - `apps/linux-mygo/ui/shell.go` 中的登录按钮
  - `supabase/migrations/` 中的 auth、profiles、RLS 变更
- 新增或修改支付、订阅计费、IAP、StoreKit。当前代码里的 subscription 指播客订阅
- 部署到生产：Supabase 生产迁移、`supabase db push`、未来 Edge Functions、macOS Release 签名、公证、App Store 上传
- 高风险本地库 schema 迁移：`SchemaV1.swift` 至 `SchemaV10.swift`，以及 `apps/linux-mygo/internal/persistence/schema.go`

## 协议边界

根仓库是 MPL-2.0，`supabase/` 是 AGPL-3.0。禁止跨边界复制代码，禁止改 LICENSE。`apps/linux-mygo` 禁止从 AGPL 的 `egoist/mygo-music` 逐行移植。

## 夜间无人值守

必须使用独立 `git worktree` 和 `agent/<task>` 分支。不得使用生产凭据或签名证书。

建议起始默认：每任务 60 万 token，每晚 200 万 token，最多重试 3 次，连续两次相同错误即停，每晚最多 4 项任务，北京时间 08:00 截止。
