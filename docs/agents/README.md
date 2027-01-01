# 多 Agent 工作流

本目录是 LarkFM 五角色自动开发流程的手册、模板和经验记录。顶层硬规则以仓库根目录 [AGENTS.md](../../AGENTS.md) 为准。

## 五个角色

| 角色 | 做什么 | 不做什么 | 手册 |
|------|--------|----------|------|
| 主管 Agent | 拆任务、预检敏感路径、派工、盯预算与重试、写晨报 | 改产品代码、合并 | [roles/supervisor.md](roles/supervisor.md) |
| 开发 Agent | 在独立 worktree 和 `agent/<task>` 分支上实现 | 自称测试已通过却未实际运行 | [roles/developer.md](roles/developer.md) |
| 测试 Agent | 跑真实测试和 `scripts/check.py`，保存日志 | 为了变绿去改产品代码 | [roles/tester.md](roles/tester.md) |
| 验收 Agent | 按验收标准逐条核对，UI 改动要录屏 | 用开发 Agent 的口头结论代替证据 | [roles/verifier.md](roles/verifier.md) |
| 维护 Agent | 把重复失败固化为测试、检查规则或长期记忆 | 只在聊天里口头提醒下次注意 | [roles/maintainer.md](roles/maintainer.md) |

任务单模板见 [templates/task-spec.md](templates/task-spec.md)。夜间晨报模板见 [templates/morning-report.md](templates/morning-report.md)。夜间队列示例见 [templates/overnight-queue.example.json](templates/overnight-queue.example.json)。重复失败记入 [lessons.md](lessons.md)。可执行验收步骤见 [verification/README.md](verification/README.md)： [存储页](verification/storage.md)、[订阅与刷新](verification/subscriptions-refresh.md)、[下载与清理](verification/downloads-cleanup.md)。夜间环境、排队和晨间复核见 [overnight.md](overnight.md)。

## 流程

```text
人类给出目标
    → 主管写出任务单并做敏感路径预检
    → 开发在独立 worktree / agent/<task> 分支实现并提交
    → 测试跑真实命令，把输出和退出码写入 .agent-runs/
    → 验收按标准给出 Pass / Rework / Needs Human
    → 主管汇总证据，开 PR 指向 develop（不合并）
    → 维护在复盘时把第二次出现的失败固化
```

Rework 回到开发。Needs Human 停下来等人类确认。触及 [AGENTS.md](../../AGENTS.md) 所列审批门禁时，主管必须标 Needs Human，不得自行放行。

## 白天跑一项任务

1. 主管用 [任务单模板](templates/task-spec.md) 写清目标、范围、路径、验收标准和所需证据。
2. 预检敏感路径和协议边界。命中审批门禁则停止，等人类确认。
3. 开发从最新 `develop` 创建独立 worktree 和 `agent/<task>` 分支。改不熟悉的模块前先弄清现有行为。
4. 开发按仓库提交说明格式提交。未实际跑过的测试不得写成已通过。
5. 测试执行任务单列出的命令，把完整输出和退出码存到 `.agent-runs/<task>/`。
6. 若改了 UI 或交互，验收按 [verification/](verification/README.md) 中对应 Skill 操作，并用 `bash scripts/record_ui_evidence.sh` 调用 `screencapture -v` 录屏，文件同样放在该目录。
7. 验收逐条对照标准，给出 Pass、Rework 或 Needs Human。
8. 主管确认证据齐全后开 PR，目标分支为 `develop`。PR 摘要命令、退出码和录屏路径。不合并。

本地证据目录 `.agent-runs/` 不入库。PR 里只写摘要和相对路径说明。

## 夜间无人值守

夜间只跑已经写好任务单、且未命中审批门禁的任务。每项任务仍走上面的开发、测试、验收闭环。操作步骤见 [overnight.md](overnight.md)。

约束：

- 启动前运行 `bash scripts/overnight_preflight.sh`，确认没有生产凭据或签名证书
- 用 `python3 scripts/overnight_runner.py` 读队列，在独立 `git worktree` 和 `agent/<task>` 分支上执行
- 建议起始默认：每任务 60 万 token，每晚 200 万 token，最多重试 3 次，连续两次相同错误即停，每晚最多 4 项任务，北京时间 08:00 截止
- 主管在截止前或队列清空后写 [晨报](templates/morning-report.md)
- 禁止合并到 `main`，禁止直接推送到 `main` 或 `develop`

## 与 pstack 技能的对应

若本机已安装 pstack，按下表选用。未安装时，按本目录手册执行同等步骤。

| 技能 | 用在何处 |
|------|----------|
| `how` | 开发改不熟悉模块前，先弄清现有行为、归属和层次 |
| `poteto-mode` | 需要按该工作风格执行、并核对原则时 |
| `setup-pstack` | 配置各角色所用模型和推理预算 |
| `create-verification-skill` | 仓库还缺少可驱动真实应用并留下证据的验收技能时 |
| `maintain-verification-skill` | 应用行为变化后，核对验收技能和功能地图是否仍准确 |
| `correct` | 同一类错误再次出现时，优先用架构、类型、检查或测试让它无法再发生 |
| `reflect` | 从本次对话提炼可长期成立的经验，再决定改哪份技能或手册 |
| `recall` | 开工或续工前，重建近期上下文和未完成事项 |
| `show-me-your-work` | 长时间或无人值守运行时，留下可审阅的决策记录，供晨间核对 |
