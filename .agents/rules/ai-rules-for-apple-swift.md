# Apple / Swift 原生客户端约定

适用于 `apps/apple/`。旧 Flutter 规则（Riverpod、Isar、HOCON、禁用 Material）**不**适用于本端。

## 包边界

- 仅维护两个本地包：`LarkFMCore`、`LarkFMInfrastructure`。不要预建 `LarkFMDesign`。
- `LarkFMCore` 只依赖 Foundation：Sendable 值类型、身份/归一化、用例与仓储/服务协议。禁止 `import SwiftUI` / `SwiftData` / `AVFoundation`。
- `LarkFMInfrastructure` 依赖 Core，实现 SwiftData、网络、播放、下载与平台适配。`@Model` 类型不得离开本包，不得传入 UI。
- App target（`Apps/macOS`、`Apps/iOS`）负责装配、Scene、菜单/生命周期；可复用页面放在 `Features/`。共享 Feature 代码禁止 `import AppKit`。
- **macOS 是独立桌面端**：导航壳与窗口/菜单语义不按 iPad 适配，不用 Catalyst 或「为 iPad 设计」充当 macOS 产品。**iOS 与 iPad 可暂共用一套**壳；与 macOS 只共享 Core/Infrastructure 业务，不共用导航壳。当前开发聚焦 macOS；M5（iOS/iPad）暂缓，启动时不得回写 macOS 壳。

## UI 与状态

- SwiftUI + Observation（`@Observable` / `@State` / 环境注入）。
- 状态流：用户事件 → FeatureModel → 用例 → 仓储/服务 → Sendable 快照 → UI。
- 不使用全局 AppState；不用 UI 直接 `@Query` 跨 actor 持有模型。
- macOS 只保留 SwiftUI `App` / `WindowGroup` 壳（场景、菜单、生命周期）。窗口内的侧栏、工具栏、列表和播放条按设计图用 SwiftUI 自绘；标题栏、红绿灯等 AppKit 只放在 `Apps/macOS`，共享 Feature 仍禁止 `import AppKit`。
- macOS 主界面不用 `NavigationSplitView` 或系统工具栏；窗口内壳自绘。设置走 SwiftUI `Settings` 场景（独立窗口，侧栏用 `SettingsLink`，与 ⌘, / App 菜单同一路径），不要嵌进主窗口内容栏。
- 语义颜色与字体跟随系统外观；不做应用内主题切换。
- `RootShellView` 按 **macOS 桌面**演进；勿用尺寸类把桌面与平板绑成「一端多用」。

## SwiftData

- 使用 `VersionedSchema` + `SchemaMigrationPlan`；本地库 `cloudKitDatabase: .none`。
- 写入经受控入口（`@ModelActor` 或等价 actor）；保存失败必须 `rollback`，不得留下半成品。
- 库打不开时展示恢复 UI，允许重试；**禁止**自动删库或 `fatalError` 作为产品恢复路径。

## 并发与语言

- Swift 6 语言模式、完整并发检查；跨隔离域只传 ID 与 Sendable 快照。
- 最低部署：iOS 17.6 / macOS 14.6（与 Package `platforms` 对齐）。

## 验收命令

修改 `apps/apple/` 时，交付前必须实跑两包测试，并 **只 build 当前聚焦平台**。当前聚焦 macOS，默认：

```bash
swift test --package-path apps/apple/Packages/LarkFMCore
swift test --package-path apps/apple/Packages/LarkFMInfrastructure
xcodebuild -project apps/apple/LarkFM.xcodeproj -scheme LarkFM-macOS -destination 'platform=macOS' build
```

不要默认再跑 `LarkFM-iOS`。仅当本次改动触及 `Apps/iOS/`、iOS 专属工程配置，或明确做 M5 / 双端冒烟时，再追加 iOS scheme：

```bash
xcodebuild -project apps/apple/LarkFM.xcodeproj -scheme LarkFM-iOS -destination 'generic/platform=iOS Simulator' build
```

未改动 `apps/desktop/` 时，不必为原生会话强制执行 Flutter 交付门。若同会话也改了 Flutter，则两边命令都要跑。
