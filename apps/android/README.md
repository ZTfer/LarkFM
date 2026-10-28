# TinyCast Android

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

仅为 P0 阶段占位。Gradle 工程与业务代码在 P1 实现。

设计见 [Monorepo 设计](../../docs/superpowers/specs/2026-10-22-native-monorepo-design.md)。
