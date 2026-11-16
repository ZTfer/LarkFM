# M5：iOS/iPadOS 本地适配（暂缓）

- 日期：2026-11-16
- 状态：**暂缓执行**（macOS MVP 代码路径已完成 M1–M4；本阶段计划已冻结备查，待主动启动）
- 依据：[全原生客户端技术方案 §11 M5](../specs/2026-10-29-native-platform-architecture.md)、[MVP 范围](../specs/2026-10-29_mvp_scope.md)
- 前置：M4 验证记录见 [records/2026-11-16_m4_verification.md](../records/2026-11-16_m4_verification.md)；macOS A44/A45 仍为人工清单

## 1. 目标与边界

在 macOS MVP 业务已通的前提下，补齐 iOS/iPadOS **原生导航与系统生命周期**：

- `AVAudioSession`、后台播放
- 锁屏 / 控制中心遥控
- 电话中断、耳机/蓝牙路由变化
- 后台下载会话与启动任务重关联
- 真机矩阵以人工清单交付，不在编码会话内假装已测完

**本阶段不启动**：M6 账号/同步、在线播客目录搜索、改动 `apps/linux-mygo` 试验线。

## 2. 已锁定决策

| 主题 | 决策 |
|------|------|
| 平台边界 | **macOS 独立桌面端**，不按 iPad 适配、不用 Catalyst /「为 iPad 设计」；**iOS 与 iPad 暂共用一套**导航与页面。M5 只改 iOS/iPad 路径，禁止为平板体验回写 macOS 壳 |
| 导航 | iPhone：`TabView`（资料库 / 搜索 / 下载 / 设置）+ `NavigationStack`；iPad：可在同一套 iOS UI 上加分栏。现有 `Features/Shared/RootShellView.swift` 视为 **macOS 桌面壳**；M5 新建或拆出 iOS/iPad 壳，业务经 `ApplicationServices` 复用，不把 macOS 壳改成尺寸类自适应「一端多用」 |
| 音频 | Infrastructure 增加 iOS-only `AudioSessionController`（`AVAudioSession` `.playback` + 激活）；中断/路由按系统策略暂停或恢复；macOS 不调用 |
| 后台 | Info.plist 最小声明 `audio`（及按需 `fetch`/`processing`）；下载用 background `URLSessionConfiguration`（固定 identifier）；启动 `getAllTasks` 重关联；强制杀进程不承诺自动恢复，重开对账沿用 `DownloadCoordinator.reconcileOnLaunch()` |
| 锁屏 | 复用并加强 `NowPlayingBridge`；不引入第三方媒体库 |
| 包边界 | 业务在 Core/Infrastructure；平台差异在 Infrastructure 适配器与 `Apps/iOS`；Features 禁止 `import UIKit` / `AppKit` |
| 真机 | 验证记录 + 人工清单；自动门以模拟器构建与包测试为准 |
| 当前优先级 | M5 **暂缓**；开发聚焦 macOS 桌面体验与业务，直到主动启动本计划 |

```mermaid
flowchart TB
  macApp[Apps_macOS] --> MacShell[RootShellView_macOS_desktop]
  iOSApp[Apps_iOS] --> IOSShell[iOS_iPad_shared_shell]
  MacShell --> AppSvc[ApplicationServices]
  IOSShell --> AppSvc
  AppSvc --> Audio[AudioSessionController_iOS]
  AppSvc --> NP[NowPlayingBridge]
  AppSvc --> DL[DownloadCoordinator]
  DL --> BGSession[Background_URLSession]
  Audio --> AVPlayer[AVPlayerEngine]
```

## 3. 工作包

### M5-01 iOS/iPad 壳与导航（不改 macOS 壳）

- 为 iOS/iPad 新建或拆出独立壳（iPhone Tab + Stack；iPad 可在同套上加分栏）；`Apps/iOS/LarkFMApp.swift` 挂到该壳
- **保留** `Features/Shared/RootShellView.swift` 作为 macOS 桌面壳；禁止用 horizontalSizeClass 把 macOS 与 iPad 绑成同一自适应壳
- `LarkFM.xcodeproj` / Info：后台音频模式等缺口；按需 entitlements
- 确认 `scenePhase` 后台仍调用 `persistPlaybackForTermination`

### M5-02 音频会话与中断

- `AudioSessionController`：activate / deactivate、interruption、routeChange
- `ApplicationServices` / `PlaybackController` 在 iOS 播放前激活；中断开始暂停，结束仅在中断前为 playing 时恢复
- 单测注入假 session / 通知，不依赖真机

### M5-03 锁屏与遥控加固

- 播放状态变化强制 `NowPlayingBridge.publish()`；倍速/跳过间隔同步 `MPRemoteCommandCenter`
- 文档记录锁屏 / 控制中心手工步骤

### M5-04 后台下载会话

- 扩展 `URLSessionDownloadTransport`：foreground / background 可配置；iOS 默认 background identifier（建议 `studio.mellowbit.larkfm.downloads`）
- `UIApplicationDelegateAdaptor`（或等价）：`handleEventsForBackgroundURLSession` 完成 handler
- 启动对账 + 任务重关联；resume 失效则安全重下
- 测试用 scripted/fake session，不依赖系统真后台调度

### M5-05 记录与交付门

- `docs/superpowers/records/` 下 M5 验证记录 + 真机/中断/锁屏人工清单
- 跑四条原生命令；未改 `apps/desktop/` 不跑 Flutter 门

## 4. 退出条件

- iOS 模拟器构建绿；音频会话与后台下载相关测试通过；macOS 回归绿
- 验证记录与真机清单齐全
- 宣称「Apple 本地版完成」仅在真机清单勾选后由负责人确认

## 5. 启动前检查

恢复执行本计划前：

1. 确认 macOS A44/A45 是否仍并行（浸泡/公证不阻塞 M5 编码，但影响「MVP 完成」声明）
2. 准备至少一台最低系统与一台当前系统真机
3. 按本文件工作包开短实施切片，勿直接扩写未编译代码

## 6. 待办快照（暂缓）

- [ ] M5-01 导航与 Info.plist
- [ ] M5-02 AVAudioSession / 中断 / 路由
- [ ] M5-03 Now Playing 加固
- [ ] M5-04 Background URLSession 与重关联
- [ ] M5-05 验证记录 + 交付门
