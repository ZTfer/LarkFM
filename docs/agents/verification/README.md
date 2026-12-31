# 验收 Skill

验收 Agent 按任务范围选用下列 Skill。每份都写了真实界面标识、命令、通过/失败条件和 `.agent-runs/` 证据要求。

| Skill | 范围 |
|-------|------|
| [storage.md](storage.md) | 存储页用量、模式切换、编辑与清理入口 |
| [subscriptions-refresh.md](subscriptions-refresh.md) | 播客订阅、Refresh All、单档 Refresh |
| [downloads-cleanup.md](downloads-cleanup.md) | 下载任务、批量下载、确认后清理 |

UI 或交互改动必须用 `scripts/record_ui_evidence.sh` 留下 `screencapture -v` 录屏。本地 RLS 用 `scripts/verify_supabase_local.sh`，禁止指向生产库。
