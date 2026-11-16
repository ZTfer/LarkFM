# Linux MyGo L6 验收记录

- 日期：2026-11-16
- 范围：Flutter 派生 sync/native-v1、邮箱 Auth、schema v6、同步引擎与 Mock 黄金用例

## 命令与退出码

| 命令 | 结果 |
|------|------|
| `cd apps/linux-mygo && CGO_ENABLED=0 go test ./...` | `Go test: 57 passed in 11 packages`，退出码 `0` |
| `cd apps/linux-mygo && go tool mygo vet .` | 无问题，退出码 `0` |

## 已交付

- [packages/contracts/sync/native-v1/SPEC.md](../../packages/contracts/sync/native-v1/SPEC.md) + 4 个黄金用例（MockRemote 单测执行）
- schema v6：`cloud_*_map` / `sync_tombstones` / `sync_meta`
- `internal/sync`：Config、HTTPAuth、KeyringSessionStore、Engine、Scheduler、MockRemote、MapOnlyMerge、tombstone push
- `internal/platform`：Keychain / secret-tool / 文件 0600 回退
- 设置页账号区：登录/注册/退出/手动同步/上次同步时间；未配置时明确提示
- Stage = L6；播放路径 10s 防抖；登录后 5 分钟周期

## 已知缺口

- 生产 Remote 仍为占位 MockRemote；未接真实 PostgREST upsert/merge 字段全集
- 未做 Google OAuth；未做与 Flutter 同账号实机双端验收
- 账号切换尚未清空本地订阅/进度等用户态（仅清 sync meta/tombstone）
- deb/rpm / GTK 实机仍后置
