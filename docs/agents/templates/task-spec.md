# 任务单

复制本模板，一项任务一份。主管填写，开发、测试、验收按同一份执行。

## 目标

- 要达成的结果：
- 完成的判定方式：

## 范围

- 做：
- 不做：

## 触及路径

- 预计修改：
- 只读参考：

## 敏感路径检查

- [ ] 未改登录、认证、账号路径（见 [AGENTS.md](../../../AGENTS.md)）
- [ ] 未新增或修改支付、订阅计费、IAP、StoreKit（当前代码中的 subscription 指播客订阅）
- [ ] 未做生产部署，未执行 `supabase db push`
- [ ] 未改 `SchemaV1.swift` 至 `SchemaV10.swift`，未改 `apps/linux-mygo/internal/persistence/schema.go`
- [ ] 不合并，不直接推送到 `main` 或 `develop`

命中任一项：停止，标 Needs Human，等人类明确确认。

## 验收标准

1.
2.
3.

## 所需证据

- [ ] 命令输出与退出码，目录 `.agent-runs/<task>/`
- [ ] `python3 scripts/check.py --base develop`
- [ ] 任务相关测试（列出具体命令）：
- [ ] UI 或交互改动的录屏（macOS：`screencapture -v`）
- [ ] PR 中的证据摘要

## 预算与重试

- token 上限（默认每任务 60 万）：
- 最多重试（默认 3 次）：
- 连续相同错误即停（默认 2 次）：

## 协议检查

- [ ] 不在根仓库（MPL-2.0）与 `supabase/`（AGPL-3.0）之间复制代码
- [ ] 不改 LICENSE
- [ ] 不从 `egoist/mygo-music` 逐行移植
