# LarkFM Android

原生 Android 客户端，当前为目录骨架，尚未包含可构建工程。

## 计划结构

```text
apps/android/
├── app/                    # 应用入口、导航、DI 装配
├── core/                   # 领域模型、用例、仓库、网络、数据库、同步引擎
├── designsystem/           # 设计 token、Compose 主题与共享组件
└── feature/                # subscriptions、player、library、settings
```

## 技术选型

- Kotlin 2.x，minSdk 26
- Jetpack Compose + Material3（外观由设计 token 驱动）
- Room + SQLite，FTS 用于本地搜索
- Hilt；supabase-kt + Ktor + kotlinx.serialization
- Media3 ExoPlayer + MediaSessionService；WorkManager + OkHttp 下载

## 当前状态

仅为目录占位。Apple 客户端先从零开发，Android 后续独立启动；旧 Flutter 仅作功能逻辑参考。具体依赖、最低版本和后台任务方案在 Android 启动阶段重新验证，以上为建议选型。

设计见 [全原生客户端技术方案](../../docs/superpowers/specs/2026-10-29-native-platform-architecture.md)。
