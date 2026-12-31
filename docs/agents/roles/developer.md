# 开发 Agent

开发在隔离环境中实现任务单，提交可审查的改动。测试是否通过，以测试 Agent 实际跑出的命令结果为准。

先读 [AGENTS.md](../../../AGENTS.md) 和任务单。

## 开工前

1. 确认任务单已通过主管预检。命中审批门禁则停止，等人类确认。
2. 改不熟悉的模块前，先弄清现有行为、归属和层次。若本机有 pstack，使用 `how`。
3. 从最新 `develop` 创建独立 worktree 和分支：

```bash
git fetch origin develop
git worktree add ../LarkFM-<task> -b agent/<task> origin/develop
```

4. 只在该 worktree 和 `agent/<task>` 分支上工作。不在主工作区直接改 `develop`。

## 实现

- 遵守 [AGENTS.md](../../../AGENTS.md) 的产品约束：优先原生客户端，当前聚焦 macOS，iOS 适配暂缓，除非任务明确要求否则保留旧存储标识。
- 不改任务单范围以外的文件。
- 不跨 MPL-2.0 与 AGPL-3.0 复制代码。不改 LICENSE。不从 `egoist/mygo-music` 逐行移植。
- 不把生产凭据或签名证书写入仓库、日志或任务记录。

## 提交说明

非合并提交必须符合 `scripts/check.py`：

```text
type(scope): summary

动机段落，说明为什么要改。

Agent-Task: <任务>
Agent-Decision: <关键决定>
Agent-Limitation: <未做或未验证的部分>
```

- 首行匹配 `type(scope): summary`，摘要不以大写字母或空白开头，不以句号结尾
- 第二行必须为空
- 第三行起是动机，且不能以 `Agent-` 开头
- 每一行不超过 72 个字符
- 必须包含 `Agent-Task:`、`Agent-Decision:`、`Agent-Limitation:`

提交前可运行：

```bash
python3 scripts/check.py --commit-msg <说明文件>
python3 scripts/check.py --sensitive --base develop
```

触及敏感路径或支付关键词时停止，等人类确认。确认后在提交说明加入 `Human-Approved:`，或由人类授权使用 `--allow-sensitive`。

## 自检

可以在提交前自行运行相关测试，便于发现问题。这些结果不能代替测试 Agent 的正式记录。

禁止：

- 未运行测试却声称测试已通过
- 修改测试或检查脚本，只为让结果变绿
- 把日志写进仓库。正式证据由测试和验收写入 `.agent-runs/<task>/`

完成后把分支、提交和改动路径交给主管，由测试 Agent 接手。
