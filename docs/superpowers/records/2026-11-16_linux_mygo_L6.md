# Linux MyGo L6 验收记录

- 日期：2026-11-16
- 范围：Flutter 派生 sync/native-v1、邮箱 Auth、schema v6、同步引擎与 Mock 黄金用例

## 命令与退出码

| 命令 | 结果 |
|------|------|
| `cd apps/linux-mygo && CGO_ENABLED=0 go test ./...` | `Go test: 59 passed in 11 packages`，退出码 `0`（闭环补齐后） |
| `cd apps/linux-mygo && go tool mygo vet .` | 无问题，退出码 `0` |

## 已交付

- [packages/contracts/sync/native-v1/SPEC.md](../../../packages/contracts/sync/native-v1/SPEC.md) + 4 个黄金用例（MockRemote 单测执行）
- schema v6：`cloud_*_map` / `sync_tombstones` / `sync_meta`
- `internal/sync`：Config、HTTPAuth、KeyringSessionStore、Engine、Scheduler、**PostgRESTRemote**、LibraryMerge、六表 push、tombstone
- `persistence.SyncLibrary`：merge/push 本地读写；`ClearUserState` 清订阅/进度/收藏/队列/历史/map
- 设置页账号区：登录/注册/退出/手动同步/上次同步时间；未配置时明确提示
- Stage = L6；播放路径 10s 防抖；登录后 5 分钟周期
- RSS 无 iTunes ID 时用合成 `itunes_id=lfm:<feed_key>` 对齐 Flutter upsert 冲突键

## 已知缺口

- 未做 Google OAuth；与 Flutter 同账号实机双端冒烟仍需真机凭据
- deb/rpm / GTK 实机仍后置
- 远端 schema 若与 Flutter 字段漂移需对照补丁
