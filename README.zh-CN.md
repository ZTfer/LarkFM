[English](README.md) | [简体中文](README.zh-CN.md)

# LarkFM

LarkFM 是按平台独立实现的播客客户端，采用 monorepo 组织。当前聚焦 [`apps/apple`](apps/apple) 中使用 Swift + SwiftUI 的 macOS 客户端。Linux 暂定 MyGo + Go，[`apps/linux-mygo`](apps/linux-mygo) 已进入 L6（登录、pull/push、墓碑）。Windows 沿用 C# + .NET + WinUI 3 方案，待 Apple 客户端稳定后启动。Android 计划使用 Kotlin + Jetpack Compose。

## 功能特性

macOS 客户端已实现订阅、播放、队列、下载、资料库搜索和本地持久化，启动时关闭账号同步。Linux 已实现 native-v1 同步流程。下面的列表是产品范围。Android 仍为目录骨架，Windows 工程尚未创建。

- **订阅**：通过 RSS 地址订阅并预览、选择剧集；已订阅播客的 Feed 可按设定间隔定时刷新。
- **播放**：后台播放与锁屏控制，支持 0.5×–2.0× 倍速、自定义快进/快退时长、连续播放、睡眠定时和播放队列。
- **离线下载**：单集、批量或按播客下载，支持暂停、恢复、取消与断点续传；可配置自动下载策略，并按类型、播客或保留数量清理缓存。
- **内容管理**：本地内容搜索、收藏、播放历史、搜索历史和已下载列表。
- **云同步**：使用 Supabase 登录后，订阅、播放历史、收藏和播放队列在多设备间增量同步。

## 技术栈

| 客户端 | 技术方向 |
|--------|----------------|
| Apple（当前，先 macOS） | Swift 6、SwiftUI、Observation、SwiftData、AVFoundation、URLSession |
| Linux（暂定） | Go、MyGo、SQLite |
| Windows（后续） | C#、.NET、WinUI 3、Windows App SDK、SQLite |
| Android（后续） | Kotlin、Jetpack Compose、Coroutines/Flow、Room、Media3 |

各端共享版本化协议与测试夹具，独立实现业务和平台 UI。

## 快速开始

- **macOS**。用 Xcode 打开 `apps/apple/LarkFM.xcodeproj`，运行 `LarkFM-macOS` scheme。iOS 有独立 target，M5 适配暂缓。详见 [Apple README](apps/apple/README.md)。
- **Linux**。MyGo 开发命令见 [Linux README](apps/linux-mygo/README.md)。

## 项目结构

```text
apps/
├── apple/            # 原生 iOS/macOS；当前产品面是 macOS
├── android/          # 原生 Android 客户端（目录骨架，无 Gradle 工程）
└── linux-mygo/       # Linux 暂定实现，MyGo + Go，当前 L6
packages/
├── contracts/        # native-v1 的 feed、behavior、sync 测试数据；api/ 与 parity/ 仍空
├── design/           # 品牌设计语义与资产，生成器按实际需要实施
└── i18n/             # 共享文案 key 与翻译源（第二阶段）
supabase/             # native-v1 云同步表与行级权限
docs/                 # 原生客户端验收记录
scripts/              # 含 Apple 合成库基线脚本
```

## 文档

- [apps/apple/README.md](apps/apple/README.md) / [apps/linux-mygo/README.md](apps/linux-mygo/README.md) / [apps/android/README.md](apps/android/README.md)：各原生客户端与当前阶段
- [docs/README.md](docs/README.md)：按任务组织的完整文档索引
- [共享用例](packages/contracts/README.md)

## 交付前检查

在仓库根目录运行 `python3 scripts/check.py`。默认检查相对 HEAD 的改动，包括未跟踪文件。
用 `--base <ref>` 指定比较起点，`--all` 跑全部平台的本地检查，`--ios` 追加模拟器构建，`--lint-only` 只运行仓库静态检查。`--sensitive` 只检查敏感路径和支付关键词；人类确认后可用 `--allow-sensitive`。

若分支已设置上游，检查还会校验尚未推送的非合并提交。可用 `python3 scripts/check.py --commit-msg <文件>` 预检提交说明。

## 开源协议

LarkFM 采用 [Mozilla Public License 2.0 (MPL-2.0)](LICENSE) 开源。

`supabase/` 下的云同步后端采用 [AGPL-3.0](supabase/LICENSE) 开源。

### 品牌与商标说明

`LarkFM` / `Lark FM` 名称、徽标、应用图标及相关品牌资产不在开源协议授权范围内，所有权利由作者保留。再分发修改或未修改的构建产物时，必须使用不同的名称和图标。
