# M6 联网同步（Apple）— 验证记录

- 阶段：M6 骨架（对齐 Flutter 派生 sync/native-v1）
- 日期：2026-11-16
- 工作区：`apps/apple`、`packages/contracts/sync/native-v1`

## 工具链 / 系统

- 与本机交付门输出一致
- 最低系统：iOS 17.6 / macOS 14.6
- 构建配置：Debug

## 已完成任务

- SchemaV7：`CloudPodcastMap` / `CloudEpisodeMap` / tombstone / sync meta
- Keychain 会话 + GoTrue 邮箱登录（`HTTPAuthClient`）
- `SyncEngine` / `SyncScheduler`（先拉后推、−2m 重叠、5 分钟周期、10s 防抖）
- MockRemote 执行 sync/native-v1 黄金用例
- Settings 账号区：登录/注册/退出/手动同步；未配置时明确提示
- 生产 Remote 仍为 Mock 占位（同 Linux L6）

## 自动检查

| 命令 | 关键结果 | 退出码 |
|------|----------|--------|
| `swift test --package-path apps/apple/Packages/LarkFMCore` | `Test run with 22 tests … passed` | 0 |
| `swift test --package-path apps/apple/Packages/LarkFMInfrastructure` | `Test run with 53 tests … passed` | 0 |
| `xcodebuild … LarkFM-macOS … build` | `** BUILD SUCCEEDED **` | 0 |

未改 `apps/desktop/`，未跑 Flutter 门；未跑 iOS scheme（本次未改 iOS 入口）。

## 已知缺口

- 真实 PostgREST 客户端与完整六表 merge/push 字段映射
- 与 Flutter / Linux 同账号实机双端冒烟
- 账号切换清空本地用户态库（订阅/进度/收藏/队列）；当前仅清 sync meta/tombstone
- Google OAuth

## 退出条件

**骨架自动门：通过。** 不宣称跨设备同步产品可用，直至实机双端与 live Remote 补齐。
