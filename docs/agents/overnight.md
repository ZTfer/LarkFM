# 夜间自主运行

第三阶段把已经写好任务单、且未命中审批门禁的任务，交给夜间队列自动跑。主管仍不改产品代码，不合并。先读 [AGENTS.md](../../AGENTS.md) 和 [流程总览](README.md)。

## GitHub 分支保护

这些设置由仓库所有者在 GitHub 网页上手动打开。脚本不会改仓库设置。

对 `main` 和 `develop` 分别配置 Ruleset 或 Branch protection：

1. 打开 GitHub 仓库 → Settings → Rules → Rulesets，或 Branches → Branch protection rules。
2. 目标分支填 `main`，再单独做一份 `develop`。
3. 打开 **Require a pull request before merging**。`main` 建议至少 1 个批准；`develop` 至少要求通过 PR 合并。
4. 打开 **Block force pushes** 和 **Restrict deletions**。
5. 如已有稳定检查，打开 **Require status checks to pass**，并勾选实际会跑的检查。
6. 不要给夜间机器账号绕过规则的权限。管理员若保留 bypass，只用于人工紧急修复。
7. 保存后，用一次指向 `develop` 的草稿 PR 确认：不能直接 push，也不能在未审查时合并。

夜间 runner 只会创建 `agent/<task-id>` 分支和独立 worktree，不会合并或推送 `develop` / `main`。

## 准备干净环境

夜间环境必须同时满足：

- 没有生产 Supabase 凭据，例如 `SUPABASE_SERVICE_ROLE_KEY`，也没有已链接的生产项目
- 没有 Apple Developer ID / 分发签名身份
- 没有 `notarytool` keychain profile
- 工作区干净，且本地或 `origin` 上有 `develop`

两种常见做法：

- **macOS 云端环境**：用一次性用户或一次性机器，不注入生产密钥和签名证书。
- **专用本机用户**：单独的 macOS 用户，不登录开发者账号，不保存公证配置。

启动前运行：

```bash
bash scripts/overnight_preflight.sh
bash scripts/overnight_preflight.sh --json
bash scripts/overnight_preflight.sh --dry-run
```

发现生产凭据或签名证书时退出码非 0，夜间任务不得启动。非 macOS 或没有 `security` 命令时，脚本会写明跳过签名检查，不会因此失败。

## 排队并启动

前几晚只放 1 到 2 项低风险任务。复制 [templates/overnight-queue.example.json](templates/overnight-queue.example.json)，改任务 `id`、路径和提示词。默认预算与 [AGENTS.md](../../AGENTS.md) 一致：

- 每晚最多 4 项
- 每任务 60 万 token，每晚 200 万 token
- 最多重试 3 次，连续两次相同错误即停
- runner 不上报 token 时，用每任务 45 分钟作为后备预算
- 北京时间 08:00 截止
- 基线分支 `develop`

先预览，不创建 worktree、不调用模型：

```bash
python3 scripts/overnight_runner.py \
  --queue docs/agents/templates/overnight-queue.example.json \
  --dry-run
```

真正执行时传入可替换的 runner 命令。命令里可以使用 `{task_id}`、`{worktree}`、`{prompt_file}`、`{log_dir}`：

```bash
python3 scripts/overnight_runner.py \
  --queue path/to/queue.json \
  --runner-cmd 'noodle run --cwd {worktree} --prompt-file {prompt_file}'
```

也可换成 Codex、Claude Code 或其他 CLI。runner 若能报告用量，在输出里写 `tokens: 123` 或 `"tokens": 123`。

每项任务会：

1. 先跑预检，失败则整晚不启动
2. 从 `develop` 建独立 worktree 和 `agent/<task-id>` 分支
3. 执行前后跑 `python3 scripts/check.py --sensitive --base develop`
4. 任务单声明或实际改到敏感路径时，标 `等待确认`，不重试
5. `apps/apple` 任务串行，避免抢同一台 macOS 桌面会话

日志和晨报写在 `.agent-runs/`，不入库。

## 晨间复核

截止前或队列清空后，主管写出 `.agent-runs/morning-report-<YYYYMMDD>.md`，格式对照 [templates/morning-report.md](templates/morning-report.md)。

人类按这个顺序看：

1. Needs Human / 等待确认
2. 失败或未完成任务及其 `.agent-runs/<task>/` 日志
3. Pass 任务的检查退出码；仍不合并
4. 维护 Agent 摘要里列出的重复失败

维护 Agent 按 [roles/maintainer.md](roles/maintainer.md) 复盘：第一次出现记入 [lessons.md](lessons.md)，第二次必须固化为回归测试、`scripts/check.py` 规则或长期记忆。
