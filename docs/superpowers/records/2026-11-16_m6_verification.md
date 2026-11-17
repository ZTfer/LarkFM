# M6 联网同步（Apple）— 验证记录

- 阶段：M6（对齐 Flutter 派生 sync/native-v1，含六表字段与冲突边界）
- 日期：2026-11-16（字段对齐续：2026-11-17）
- 工作区：`apps/apple`、`packages/contracts/sync/native-v1`

## 工具链 / 系统

- 与本机交付门输出一致
- 最低系统：iOS 17.6 / macOS 14.6
- 构建配置：Debug

## 已完成任务

- SchemaV7：`CloudPodcastMap` / `CloudEpisodeMap` / tombstone / sync meta
- SchemaV8：`itunesID` on podcast map、`contentUpdatedAt` on episodes（LWW）
- Keychain 会话 + GoTrue 邮箱登录（`HTTPAuthClient`）
- `HTTPSyncRemote` PostgREST（含 `rss_urls` JSON 数组编解码）
- `SyncEngine` / `SyncScheduler`（先拉后推、−2m 重叠、5 分钟周期、10s 防抖）
- `SyncLocalBridge` 六表 merge/push 对齐 Flutter：
  - 字段：`rss_urls` / `audio_url` / `duration` / `last_updated` / progress 字段
  - 冲突：`itunes_id`（含 `fk:<feed_key>`）、`guid,podcast_id`、内容时间戳 LWW
  - 订阅：tombstone skip + `last_pushed_subscriptions` 镜像退订
  - 收藏/队列：云端行 id 镜像删除；队列 **position local-wins**
  - 历史：写入 ListeningHistory + EpisodeState；`_changedSince` 过滤 push
- MockRemote 执行 sync/native-v1 黄金用例
- Settings 账号区：登录/注册/退出/手动同步

## 自动检查

| 命令 | 关键结果 | 退出码 |
|------|----------|--------|
| `swift test --package-path apps/apple/Packages/LarkFMCore` | `Test run with 28 tests in 1 suite passed` | 0 |
| `swift test --package-path apps/apple/Packages/LarkFMInfrastructure` | `Test run with 57 tests in 2 suites passed` | 0 |
| `xcodebuild … LarkFM-macOS … build` | `** BUILD SUCCEEDED **` | 0 |

未改 `apps/desktop/`，未跑 Flutter 门；未跑 iOS scheme（本次未改 iOS 入口）。

## 自动化覆盖

业务逻辑包测矩阵见 [2026-11-17_apple_business_test_coverage.md](2026-11-17_apple_business_test_coverage.md)。

## 已知缺口

- 与 Flutter / Linux 同账号实机双端冒烟
- 账号切换清空本地用户态库（订阅/进度/收藏/队列）；当前仅清 sync meta/tombstone
- Google OAuth

## 退出条件

**六表字段/冲突自动门：以交付门结果为准。** 不宣称跨设备同步产品可用，直至实机双端冒烟通过。
