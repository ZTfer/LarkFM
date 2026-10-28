# LarkFM Apple（iOS + macOS）

原生 Apple 客户端，当前为 Xcode 工程骨架：`LarkFM.xcodeproj` 含 iOS 与 macOS 共用的 app target 及占位视图。

## 计划结构

```text
apps/apple/
├── LarkFM.xcodeproj        # iOS + macOS app target
├── LarkFM/                 # App 入口与占位视图
└── Packages/               # P2 计划
    ├── LarkFMKit/          # 领域、用例、同步引擎、RSS 解析、远端 API
    ├── LarkFMData/         # GRDB、迁移、文件存储、Keychain
    └── LarkFMDesign/       # 生成的设计 token 与共享 SwiftUI 组件
```

## 技术选型

- Swift 6，启用严格并发检查
- iOS 17 / macOS 14 起
- GRDB（SQLite）本地数据库
- SwiftUI；AVPlayer + AVAudioSession 播放；URLSession 后台下载
- 契约用例通过 Swift Testing 执行

## 当前状态

目前只有 `LarkFM.xcodeproj` 与占位的 `LarkFM/` 目录。workspace、Swift Package 与业务代码在 P2 实现。

设计见 [Monorepo 设计](../../docs/superpowers/specs/2026-10-22-native-monorepo-design.md)。
