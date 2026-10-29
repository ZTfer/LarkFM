# LarkFM Apple（iOS + macOS）

原生 Apple 客户端，当前为 Xcode 工程骨架：`LarkFM.xcodeproj` 含 iOS 与 macOS 共用的 app target 及占位视图。

## 开发方向

Apple 从零开发，旧 Flutter 仅作功能与业务逻辑参考。采用 Swift 6 + SwiftUI + Observation + SwiftData，iOS/macOS 共享 Swift 内核，各自拥有应用入口和系统适配。不迁移旧 Isar 数据，不兼容旧客户端接口。

macOS MVP 使用系统默认外观，不启用主题功能：不提供主题切换、自定义配色或主题存储，不引入主题管理器与 token 生成器。系统控件自然响应系统明暗外观。

当前技术方案见 [全原生客户端技术方案](../../docs/superpowers/specs/2026-10-29-native-platform-architecture.md)。以下是目标结构，尚未实施：

```text
apps/apple/
├── LarkFM.xcodeproj        # 计划拆分 iOS/macOS 两个 app target
├── Apps/                   # 各平台入口与生命周期（计划）
├── Features/               # SwiftUI 页面与功能状态（计划）
└── Packages/               # 本地 Swift Package（计划）
    ├── LarkFMCore/         # 值类型、业务规则、用例与能力协议
    └── LarkFMInfrastructure/ # SwiftData、网络、播放、下载、系统适配
```

MVP 只创建上述两个 package。复用视图先放在 app 内的 `Features/Shared`；`LarkFMDesign` 留待后续有实际需求时评估。

## MVP 开发文档

- [范围与产品规则](../../docs/superpowers/specs/2026-10-29_mvp_scope.md)：macOS 首版 F01–F14、默认参数、异常行为和后置功能。
- [分阶段交付计划](../../docs/superpowers/plans/2026-10-29_mvp_delivery_plan.md)：M1–M4 任务、最早体验切片 E1、估算与检查入口。
- [验收清单](../../docs/superpowers/specs/2026-10-29_mvp_acceptance.md)：A01–A45 用例、需求覆盖与发布证据。

以上文档均为待实施基线，不能据此认定原生功能已完成。先交付 macOS MVP，再验收 iOS/iPadOS 本地版，账号与同步另立阶段。

## 技术选型

- Swift 6，启用严格并发检查
- 最低版本建议沿用骨架的 iOS 17.6 / macOS 14.6；工具链在 M1 固定
- SwiftData 版本化本地数据库；模型对象不跨 actor，界面读取值类型快照
- SwiftUI + Observation；AVPlayer，iOS 单独使用 AVAudioSession；URLSession 下载
- Swift Testing + 平台 UI 测试；执行新的 native-v1 共享契约
- 先完成本地闭环，后接统一跨平台后端；不采用 CloudKit 作为主同步通道

## 当前状态

目前只有 `LarkFM.xcodeproj` 与占位的 `LarkFM/` 目录，仍是 iOS/macOS 共用 app target。新方案中的两个 target、Swift Package 与业务代码尚未实现，按 M1–M6 顺序交付。
