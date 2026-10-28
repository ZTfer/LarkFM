# TinyCast Apple（iOS + macOS）

原生 Apple 客户端，当前为目录骨架，尚未包含可构建工程。

## 计划结构

```text
apps/apple/
├── TinyCast.xcworkspace
├── TinyCastApp/            # iOS 与 macOS app target
└── Packages/
    ├── TinyCastKit/        # 领域、用例、同步引擎、RSS 解析、远端 API
    ├── TinyCastData/       # GRDB、迁移、文件存储、Keychain
    └── TinyCastDesign/     # 生成的设计 token 与共享 SwiftUI 组件
```

## 技术选型

- Swift 6，启用严格并发检查
- iOS 17 / macOS 14 起
- GRDB（SQLite）本地数据库
- SwiftUI；AVPlayer + AVAudioSession 播放；URLSession 后台下载
- 契约用例通过 Swift Testing 执行

## 当前状态

仅为 P0 阶段占位。业务代码、Xcode workspace 与 Package.swift 在 P2 实现。

设计见 [Monorepo 设计](../../docs/superpowers/specs/2026-10-22-native-monorepo-design.md)。
