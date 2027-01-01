# 经验记录

维护 Agent 在此登记重复失败。同一类失败第二次出现时，必须固化为回归测试、`scripts/check.py` 规则或长期记忆，并更新本表。

## 写法

- 一类失败占一行。现象写可观察的错误，不写空泛提醒。
- 「次数」从 1 起算。第 2 次必须填写固化方式和落点。
- 固化方式只填：回归测试、`scripts/check.py`、长期记忆。
- 落点写具体路径，例如测试名、检查函数或手册章节。
- 状态只填：观察中、已固化、无法自动化。
- 不记录一次性 SHA、临时路径或密钥。

## 记录

| 日期 | 现象 | 次数 | 固化方式 | 落点 | 状态 |
|------|------|------|----------|------|------|
| 2026-12-31 | 默认并行 `swift test` 跑 `LarkFMInfrastructure` 时，历史 `VersionedSchema` 与当前模型共用 `SubscriptionRecord` 等实体名，偶发 `NSUnknownKeyException`，或保存时 `autoDownloadEnabled` / `autoDownloadLimit` 变成 nil；`--no-parallel` 可通过 | 2 | 回归测试 | `LarkFMInfrastructureSchemaTests` 独立进程跑迁移测试；`PersistenceStore.open` 使用唯一内存库名并串行化 `ModelContainer` 创建 | 已固化 |
