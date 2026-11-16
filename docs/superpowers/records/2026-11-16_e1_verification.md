# E1 最小播放与续播 — 验证记录

- 阶段：E1（AVPlayer 全局播放器、会话隔离、进度节流落盘、重启暂停续播）
- 日期：2026-11-16
- 工作区：`apps/apple` Packages / Features；`packages/contracts/behavior/native-v1`

## 工具链 / 系统

- Xcode 27.2 (27B52)
- Swift 6.4.2 / 工程 `SWIFT_VERSION=6.0`
- 最低系统：iOS 17.6 / macOS 14.6
- 构建配置：Debug

## 已完成任务

- E1-01：Core `PlaybackSessionID` / `PlaybackStatus` / `EpisodePlaybackIdentity` / `EpisodeStateSnapshot` + 节流策略；behavior 夹具 `e1-pause-persist` / `e1-restore-paused`
- E1-02：SchemaV3 `EpisodeStateRecord`、轻量迁移、`EpisodeStateStore`；磁盘重开与切集不串写测试
- E1-03：`AVPlayerEngine` + `@MainActor PlaybackController`（会话过滤、~5s 节流、暂停/seek/切集补写、启动暂停恢复）
- E1-04：剧集行 Play、`PlayerBarView` seek/暂停；`ApplicationServices` 挂载与进程退出补写

## 自动检查

| 命令 | 关键结果 | 退出码 |
|------|----------|--------|
| `swift test --package-path apps/apple/Packages/LarkFMCore` | `Test run with 10 tests … passed` | 0 |
| `swift test --package-path apps/apple/Packages/LarkFMInfrastructure` | `Test run with 19 tests … passed` | 0 |
| `xcodebuild … LarkFM-macOS … build` | `** BUILD SUCCEEDED **` | 0 |
| `xcodebuild … LarkFM-iOS … build` | `** BUILD SUCCEEDED **` | 0 |

未改 `apps/desktop/`，未跑 Flutter 门。

## 覆盖要点

- 暂停补写位置；重启/restore 默认暂停且定位到已存毫秒
- 旧会话回调丢弃；切集先补写旧集再开新会话
- EpisodeState 写入 → 关 store → 重开位置一致；两集互不串写

## 手工演示脚本

1. 新安装 / 清库 → 添加 RSS → 选剧集 → Play
2. 拖动进度条 seek → 暂停 → 退出应用
3. 重开 → 底部播放条显示同一集，进度为保存位置，**保持暂停**（不自动发声）

## 遗留 / 下一步

- 队列、连续播放、睡眠、收藏/历史、下载优先
- macOS Now Playing / 媒体键（M3-06）
- iOS/macOS 完整后台音频会话（E1 仅前台可听）
- M2-04 刷新协调（可并行）

## 退出条件

**通过**（本切片范围：自动门 + 行为契约测试；手工脚本需在本机再跑一遍确认可听）。
