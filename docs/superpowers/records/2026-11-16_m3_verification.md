# M3 收听、队列与系统控制 — 验证记录

- 阶段：M3-01～M3-06
- 日期：2026-11-16
- 工作区：`apps/apple`、`packages/contracts/behavior/native-v1`

## 工具链 / 系统

- Xcode 27.2 (27B52)
- Swift 6.4.2 / 工程 `SWIFT_VERSION=6.0`
- 最低系统：iOS 17.6 / macOS 14.6
- 构建配置：Debug

## 已完成任务

- M3-01：倍速、跳过、失败重试、PlayerBar 控件
- M3-02：显式已听/未听、完成态覆盖保护、重播清完成
- M3-03：SchemaV5 队列持久化、连续播放消费队首、Queue UI
- M3-04：壁钟 SleepTimer（分钟 / 本集结束），阻断下一集
- M3-05：收藏与收听历史；清历史保留进度；删除播客级联清理
- M3-06：`NowPlayingBridge` + 远程命令；macOS 菜单快捷键（刷新/播放/跳过）

## 自动检查

| 命令 | 关键结果 | 退出码 |
|------|----------|--------|
| `swift test --package-path apps/apple/Packages/LarkFMCore` | `Test run with 12 tests … passed` | 0 |
| `swift test --package-path apps/apple/Packages/LarkFMInfrastructure` | `Test run with 34 tests … passed` | 0 |
| `xcodebuild … LarkFM-macOS … build` | `** BUILD SUCCEEDED **` | 0 |
| `xcodebuild … LarkFM-iOS … build` | `** BUILD SUCCEEDED **` | 0 |

未改 `apps/desktop/`，未跑 Flutter 门。

## 覆盖要点

- 连续播放消费队列；睡眠本集结束阻断下一集
- 队列磁盘重开保序；重复加入不复制
- 清历史不动 EpisodeState / Favorite
- Now Playing / Remote Command 已接线（需手工听真实源确认系统控件）

## 手工

1. 添加 RSS → 播放 → 倍速/跳过 → 加入队列 → 自然结束应播下一集  
2. Sleep「本集结束」→ 自然结束应停在当前集  
3. 收藏 / 历史 / 清除历史  
4. macOS Now Playing 与 ⌘P / ⌘← / ⌘→ / ⌘R  

## 遗留 / 下一步

- M4：本地搜索、下载与清理、自动下载策略  
- 完整后台音频会话与媒体键边界场景  
- 关窗后 Dock 重开主窗口的手工确认  

## 退出条件

**通过**（本切片自动门 + 行为测试；系统媒体与真实收听需本机再确认）。
