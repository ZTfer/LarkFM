# Linux MyGo L1 验证记录

- 日期：2026-11-16
- 范围：`apps/linux-mygo` L1 SQLite 持久化与恢复壳
- 开发机：darwin/arm64，Go 1.27.4，MyGo v0.9.1，modernc.org/sqlite v1.62.0

## 交付内容

- Schema v1：`feeds` + `subscriptions` + `schema_migrations`
- `core.SubscriptionRepository` + persistence 实现；磁盘写→关→重开
- `app.Services` Bootstrap / Retry；失败不删库
- UI：打开失败显示错误与「重试」
- `FeedKey` / URL 归一化对齐 `packages/contracts/feeds/native-v1/vectors/feed-key.json`

## 命令与结果

```bash
cd apps/linux-mygo
CGO_ENABLED=0 go test ./...
# 10 passed in 10 packages；退出码 0

go tool mygo vet .
# 退出码 0
```

## 已知缺口

- Linux 实机路径（`$XDG_DATA_HOME/LarkFM`）与开窗未在本记录验证。
- 尚无 Episode / 刷新 / 删除播客；属 L2。
