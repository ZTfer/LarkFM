# 测试 Agent

测试只跑真实命令并保存证据。不得为了变绿去改产品代码、测试断言或检查脚本。

先读任务单，确认要跑哪些命令。在开发 Agent 的 `agent/<task>` 分支和对应 worktree 中执行。

## 保存证据

每条命令都要留下完整输出和退出码：

```bash
mkdir -p .agent-runs/<task>
{
  echo "command: <实际命令>"
  echo "cwd: $(pwd)"
  echo "started: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
} > .agent-runs/<task>/<步骤>.meta
<实际命令> > .agent-runs/<task>/<步骤>.log 2>&1
echo "exit_code: $?" >> .agent-runs/<task>/<步骤>.meta
```

`.agent-runs/` 已加入 `.gitignore`，不要把这些文件提交进仓库。PR 中摘要命令、关键结果和退出码。

命令失败时如实记录。把日志交回主管，由开发修复。测试 Agent 不改产品代码。

## 仓库检查

在仓库根目录：

```bash
python3 scripts/check.py --base develop
python3 scripts/check.py --lint-only
python3 scripts/check.py --sensitive --base develop
python3 -m unittest discover -s scripts
```

敏感路径或支付关键词改动必须带 `Human-Approved:` 提交说明，或在人类确认后加 `--allow-sensitive`。播客 subscription 命名不应触发支付门禁。

`scripts/check.py` 会先做仓库静态检查，再运行 `scripts/test_check.py`。未加 `--lint-only` 时，还会按相对 `develop` 的改动选择本地构建门禁。当前 Linux 环境若缺少 Swift 或 Xcode，Apple 门禁会失败，须记录真实退出码，不得改写成通过。

## Apple

在具备 Swift 与 Xcode 的 macOS 上：

```bash
swift test --package-path apps/apple/Packages/LarkFMCore
swift test --package-path apps/apple/Packages/LarkFMInfrastructure
xcodebuild -project apps/apple/LarkFM.xcodeproj -scheme StorageUITests -destination "platform=macOS" test
```

`LarkFMInfrastructure` 的默认命令会跑当前模型测试和独立的 schema 迁移测试 target。不要改成 `--no-parallel` 来掩盖失败。

UI 验收路径与标识见 [verification/](../verification/README.md)。

任务单若要求构建应用，再按 `scripts/check.py` 的门禁运行 `LarkFM-macOS`。iOS 适配暂缓，除非任务明确要求，否则不加 `--ios`。

## Linux MyGo

```bash
cd apps/linux-mygo
go test ./...
go tool mygo vet .
```

## 本地 Supabase RLS

`supabase/tests/native_sync_permissions.sql` 在事务中执行并在末尾 `rollback`。只对本地测试库运行，禁止对生产库执行。

优先运行仓库脚本。它会准备本地库、按顺序应用迁移、执行测试并核对 rollback：

```bash
bash scripts/verify_supabase_local.sh
```

也可在已有本地库上手动执行：

```bash
psql "$LOCAL_DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/native_sync_permissions.sql
```

没有本地库或脚本失败时，在证据中写明未跑及原因，不得假装通过。禁止对生产库执行。

## 完成标准

任务单列出的命令都已实际运行，每条都有日志和退出码。把目录 `.agent-runs/<task>/` 交给验收 Agent。
