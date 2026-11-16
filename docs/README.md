# LarkFM 文档索引

本目录存放 LarkFM 的领域文档与专题手册。根级 [AGENTS.md](../AGENTS.md) 是开发约定与 AI agent 的入口；本文件只负责文档导航。

## 按任务查找

| 你要做的事 | 文档 |
|------------|------|
| 配置 Supabase 凭据、排查初始化 | [guides/supabase_setup.md](guides/supabase_setup.md) |
| 理解本地 Isar 数据库、修改 Collection | [reference/database.md](reference/database.md) |
| 调用下载、暂停/恢复、清理缓存 | [guides/audio_download_usage.md](guides/audio_download_usage.md) |
| 了解下载文件命名与路径规则 | [reference/uuid_filename_guide.md](reference/uuid_filename_guide.md) |
| 下载失败、找不到文件、检索日志 | [debugging/download_debug_guide.md](debugging/download_debug_guide.md) |
| 下载队列不执行或卡住 | [debugging/download_queue_debug.md](debugging/download_queue_debug.md) |
| 云同步不生效、步骤失败、删除未传播 | [debugging/sync_debug_guide.md](debugging/sync_debug_guide.md) |
| 处理各平台沙盒、权限与文件访问 | [reference/platform_permissions.md](reference/platform_permissions.md) |
| 理解或扩展 HOCON 主题 | [theme/overview.md](theme/overview.md)、[colors.md](theme/colors.md)、[typography.md](theme/typography.md) |
| 开发 Apple 原生客户端、了解 Windows/Android 后续路线 | [superpowers/specs/2026-10-29-native-platform-architecture.md](superpowers/specs/2026-10-29-native-platform-architecture.md) |
| 确认 macOS MVP 范围、默认行为与后置功能 | [superpowers/specs/2026-10-29_mvp_scope.md](superpowers/specs/2026-10-29_mvp_scope.md) |
| 按阶段安排 MVP 开发、查看近期任务与交付门 | [superpowers/plans/2026-10-29_mvp_delivery_plan.md](superpowers/plans/2026-10-29_mvp_delivery_plan.md) |
| M5 iOS/iPadOS 本地适配（暂缓，备查） | [superpowers/plans/2026-11-16_m5_ios_ipados_adaptation.md](superpowers/plans/2026-11-16_m5_ios_ipados_adaptation.md) |
| Linux MyGo 试验线功能迁移（F01–F14 / L0–L6） | [superpowers/plans/2026-11-16_linux_mygo_migration_plan.md](superpowers/plans/2026-11-16_linux_mygo_migration_plan.md) |
| 查阅 Linux MyGo L0 工程壳验证 | [superpowers/records/2026-11-16_linux_mygo_l0_verification.md](superpowers/records/2026-11-16_linux_mygo_l0_verification.md) |
| 查阅 Linux MyGo L1 持久化验证 | [superpowers/records/2026-11-16_linux_mygo_l1_verification.md](superpowers/records/2026-11-16_linux_mygo_l1_verification.md) |
| 查阅 Linux MyGo L2 Feed 闭环验证 | [superpowers/records/2026-11-16_linux_mygo_l2_verification.md](superpowers/records/2026-11-16_linux_mygo_l2_verification.md) |
| 查阅 Linux MyGo E1 最早体验验证 | [superpowers/records/2026-11-16_linux_mygo_e1_verification.md](superpowers/records/2026-11-16_linux_mygo_e1_verification.md) |
| 查阅 Linux MyGo L3 收听闭环验证 | [superpowers/records/2026-11-16_linux_mygo_l3_verification.md](superpowers/records/2026-11-16_linux_mygo_l3_verification.md) |
| 查阅 M1 阶段验证记录（工具链、命令、退出码） | [superpowers/records/2026-11-15_m1_verification.md](superpowers/records/2026-11-15_m1_verification.md) |
| 查阅 M2-01～03 Feed 契约/解析/添加闭环验证 | [superpowers/records/2026-11-15_m2_01_03_verification.md](superpowers/records/2026-11-15_m2_01_03_verification.md) |
| 执行 MVP 验收、查找需求对应的用例与证据格式 | [superpowers/specs/2026-10-29_mvp_acceptance.md](superpowers/specs/2026-10-29_mvp_acceptance.md) |
| 查阅旧 monorepo 重构讨论（历史提案） | [superpowers/specs/2026-10-22-native-monorepo-design.md](superpowers/specs/2026-10-22-native-monorepo-design.md) |

## 目录结构

```text
docs/
├── guides/        # 配置与使用：Supabase、下载 API
├── debugging/     # 故障排查：同步、下载、下载队列
├── reference/     # 事实与规格：数据库、平台权限、文件命名
├── theme/         # HOCON 主题系统
└── superpowers/   # 设计与实施规格、阶段验证记录
```

## 文档约定

- guides/reference/debugging/theme 中的既有手册主要描述旧 Flutter 实现（位于 `apps/desktop`），供功能逻辑参考。原生开发方向以全原生客户端技术方案为准，是否落地以实际代码为准。文档中的代码路径均相对仓库根目录。
- 新增专题文档按用途放入对应目录，并在本索引补一行；文件名使用 snake_case，设计规格沿用 `superpowers/` 的日期前缀命名。
- 文档之间的链接使用相对路径，移动文件时同步修正引用。
