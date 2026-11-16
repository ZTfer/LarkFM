# LarkFM Apple（iOS + macOS）

原生 Apple 客户端。M1 工程基础与 M2-01～03（native-v1 契约、RSS 解析、添加订阅 UI）已落地；刷新协调与 E1 播放后续交付。

## 工具链（M1 固定）

| 项 | 值 |
|----|----|
| Xcode | 27.2 (Build 27B52) |
| Swift | 6.4.2（工程 `SWIFT_VERSION=6.0` 语言模式） |
| 最低系统 | iOS 17.6 / macOS 14.6 |
| Bundle ID | macOS `studio.mellowbit.larkfm`；iOS `studio.mellowbit.larkfm.ios` |
| 持久化 | SwiftData + SchemaV1（不接 CloudKit） |

## 目录结构

```text
apps/apple/
├── LarkFM.xcodeproj
├── Apps/
│   ├── macOS/          # LarkFM-macOS 入口、entitlements、Assets
│   └── iOS/            # LarkFM-iOS 入口、Assets
├── Features/
│   └── Shared/         # 跨平台壳 UI（禁止 AppKit）
└── Packages/
    ├── LarkFMCore/             # Foundation only：值类型、协议
    └── LarkFMInfrastructure/   # SwiftData、ApplicationServices
```

## 可执行检查命令

在仓库根目录执行。当前聚焦 macOS：一次只 build 对应平台，默认不必连跑 iOS。

```bash
swift test --package-path apps/apple/Packages/LarkFMCore
swift test --package-path apps/apple/Packages/LarkFMInfrastructure
xcodebuild -project apps/apple/LarkFM.xcodeproj -scheme LarkFM-macOS -destination 'platform=macOS' build
```

改动 iOS 入口或做双端冒烟时再追加：

```bash
xcodebuild -project apps/apple/LarkFM.xcodeproj -scheme LarkFM-iOS -destination 'generic/platform=iOS Simulator' build
```

预期：`swift test` 全部通过；所跑 `xcodebuild` 末行 `** BUILD SUCCEEDED **`，退出码 0。

在 Xcode 中打开 `apps/apple/LarkFM.xcodeproj`，选择当前聚焦的 scheme（现为 `LarkFM-macOS`）即可运行。库打开失败时显示恢复界面，可重试，不会自动删库。

## 开发方向

Apple 从零开发，旧 Flutter 仅作功能与业务逻辑参考。采用 Swift 6 + SwiftUI + Observation + SwiftData；AppKit/UIKit 仅在系统能力需要时经适配层接入。不迁移旧 Isar 数据，不兼容旧客户端接口。

macOS MVP 使用系统默认外观，不启用主题功能。

技术方案见 [全原生客户端技术方案](../../docs/superpowers/specs/2026-10-29-native-platform-architecture.md)。

## MVP 开发文档

- [范围与产品规则](../../docs/superpowers/specs/2026-10-29_mvp_scope.md)
- [分阶段交付计划](../../docs/superpowers/plans/2026-10-29_mvp_delivery_plan.md)
- [验收清单](../../docs/superpowers/specs/2026-10-29_mvp_acceptance.md)
- [M1 验证记录](../../docs/superpowers/records/2026-11-15_m1_verification.md)
