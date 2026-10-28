# TinyCast 改名方案

> 日期：2026-10-27  
> 状态：已执行（2026-10-28）  
> 关联：[原生多客户端 monorepo 重构设计](2026-10-22-native-monorepo-design.md)

## 决定（2026-10-28）

采用 **LarkFM**：

- 包名：`larkfm`
- 显示名：`LarkFM`
- Bundle ID：`studio.mellowbit.larkfm`

## 执行记录（2026-10-28）

- 包名与 import：`tinycast` → `larkfm`；`apps/desktop` 内 904 处 `package:tinycast/` 已替换
- Bundle ID：Android `namespace` / `applicationId`、iOS 与 macOS `PRODUCT_BUNDLE_IDENTIFIER`、RunnerTests 后缀 → `studio.mellowbit.larkfm`
- 显示名：Android `android:label`、iOS `CFBundleDisplayName` / `CFBundleName`、macOS `PRODUCT_NAME`、Windows 窗口标题与资源、Linux `BINARY_NAME` 与窗口标题、Web title / manifest → `LarkFM`（可执行文件名用 `larkfm`）
- 代码常量：`AppConstants.appName`、`Logger` 默认标签、User-Agent → `LarkFM`
- 冻结未改：Isar 数据库名 `tinycast`、SharedPreferences 键 `tinycast_storage` / `tinycast_settings` / `tinycast_cache`、加密盐 `tinycast:audio:`
- 冻结未改：Supabase deep link `io.supabase.tinycast`（必须与 Supabase 控制台的 redirect URL 保持一致）
- GitHub 仓库：`ZTfer/Tinycast` → `ZTfer/LarkFM`（2026-10-28 已改名，旧地址自动重定向）
- 注意：Bundle ID 变化后 macOS 沙盒容器由 `~/Library/Containers/com.example.tinycast/` 变为 `~/Library/Containers/studio.mellowbit.larkfm/`，旧本地数据不会自动迁移

## 背景

本项目原名 **TinyCast**（当时仓库为 `ZTfer/Tinycast`），与 GitHub 上的同名项目 [abue-ammar/tinycast](https://github.com/abue-ammar/tinycast) 撞名。对方是一个 macOS 启动器（Swift），8.8k stars，拥有 [tinycast.dev](https://tinycast.dev) 域名、Homebrew 第三方 tap（`abue-ammar/tinycast`）、Discord 社区，今天仍在活跃更新。

### 碰撞分析

- **技术层面**：两者 owner 不同、分类不同（播客客户端 vs macOS 启动器），无直接冲突。
- **发现性**：搜索 "Tinycast" 只会命中对方的 8.8k star 项目，本项目不可见。
- **分发层面**：
  - **macOS**：对方已通过 Homebrew tap 分发，App Store 名称虽未被占用（iTunes Search 无精确匹配），但品牌认知已建立。
  - **App Store / Google Play**：应用商店要求名称唯一，发布时必然冲突。
  - **pub.dev**：`tinycast` 包名当前可用（404），但一旦发布即被占用。
- **商标风险**：对方 license 为 "Other"（非标准开源），域名、品牌、社区已建立，未来可能注册商标。不同分类降低风险但不消除。

### 结论

本项目处于个人 playground 阶段，bundle id 仍为占位符 `com.example.tinycast`，无线上用户数据。**现在是最便宜的改名窗口**：发布前改名不涉及数据迁移，成本远低于发布后改名。

## 当前状态

### 需要改动的标识符

| 类型 | 位置 | 当前值 | 说明 |
|------|------|--------|------|
| **包名** | `pubspec.yaml:4` | `name: tinycast` | 所有 `package:larkfm/...` import 依赖此名 |
| **Bundle ID (Android)** | `android/app/build.gradle.kts:24` | `com.example.tinycast` | 占位符，发布前必须改为真实 reverse-DNS |
| **Bundle ID (iOS)** | `ios/Runner.xcodeproj/project.pbxproj:490,673,696` | `com.example.tinycast` | 同上 |
| **Bundle ID (macOS)** | `macos/Runner/Configs/AppInfo.xcconfig:11` | `com.example.tinycast` | 同上 |
| **显示名 (Android)** | `android/app/src/main/AndroidManifest.xml:7` | `android:label="tinycast"` | 用户可见的应用名 |
| **显示名 (macOS)** | `macos/Runner/Configs/AppInfo.xcconfig:8` | `PRODUCT_NAME = tinycast` | 用户可见的应用名 |
| **显示名 (iOS)** | `ios/Runner/Info.plist:9,17` | `CFBundleDisplayName` / `CFBundleName` | 用户可见的应用名 |
| **窗口标题 (Windows)** | `windows/runner/main.cpp:30` | `window.Create(L"tinycast", ...)` | 用户可见的窗口标题 |
| **二进制名 (Linux)** | `linux/CMakeLists.txt:7` | `BINARY_NAME "tinycast"` | 可执行文件名 |
| **README 标题** | `README.md:3`, `README.zh-CN.md:3` | `# Tinycast` | 文档入口 |
| **应用常量** | `lib/core/utils/app_constants.dart:11` | `appName = 'TinyCast'` | 代码内应用名引用 |
| **日志标签** | `lib/core/utils/logger.dart:26` | `_defaultTag = 'TinyCast'` | 日志输出标识 |

### 需要冻结的存储标识符

以下标识符已用于本地数据存储，**改名时保持不变**以避免数据迁移：

| 类型 | 位置 | 当前值 | 说明 |
|------|------|--------|------|
| **Isar 数据库名** | `lib/data/database/isar_service.dart:17` | `_databaseName = 'tinycast'` | 本地数据库文件名 |
| **SharedPreferences 键** | `lib/core/utils/app_constants.dart:38,41,44` | `tinycast_storage` / `tinycast_settings` / `tinycast_cache` | 本地设置存储键 |
| **加密盐** | `lib/data/services/file_storage_service.dart:308` | `'tinycast:audio:$episodeId'` | 文件加密密钥派生 |

**策略**：将"产品名"与"技术标识"解耦。产品名（显示名、包名、仓库名）全部替换；技术标识（数据库名、存储键、加密盐）冻结，确保现有用户数据无需迁移。

## 候选名称评估

### 核查渠道

- **pub.dev**：`https://pub.dev/api/packages/<name>`（404 = 可用）
- **Homebrew 官方 cask**：`https://formulae.brew.sh/api/cask/<name>.json`（404 = 可用）
- **App Store (macOS)**：iTunes Search API（近似匹配，最终需在 App Store Connect 确认）
- **GitHub 仓库**：`gh api search/repositories?q=<name>+in:name`（检查是否有同名项目）
- **域名**：`dig +short <name>.dev A`（DNS 解析，198.19.x.x 为本地代理地址表示未注册）
- **商标**：无免费可编程渠道，需人工检索 USPTO / EUIPO / CNIPA

### 第一轮候选（pod + 鸟意象）

| 名称 | pub.dev | Homebrew | App Store | GitHub | 域名 | 结论 |
|------|---------|----------|-----------|--------|------|------|
| **podlark** | ✅ 404 | ✅ 404 | ✅ 无匹配 | ✅ 无仓库 | ✅ 未注册 | **推荐** |
| **podwren** | ✅ 404 | ✅ 404 | ✅ 无匹配 | ✅ 无仓库 | ✅ 未注册 | **推荐** |
| **podfinch** | ✅ 404 | ⚠️ 超时 | ⚠️ 有 Peapod | ✅ 无仓库 | ✅ 未注册 | 推荐 |
| pipcast | ✅ 404 | ✅ 404 | ⚠️ 模糊匹配 | ❌ 3 星仓库（Tinycast fork） | ⚠️ 已解析 | 碰撞 |
| tinytone | ✅ 404 | ✅ 404 | ✅ 无匹配 | ⚠️ 0 星仓库 | ⚠️ 已解析 | 轻微碰撞 |
| nanocast | ✅ 404 | ✅ 404 | ⚠️ 模糊匹配 | ⚠️ 0 星仓库 | ⚠️ 已解析 | Apple 商标风险 |
| tinnis | ✅ 404 | ⚠️ 000 | ⚠️ 模糊匹配 | ⚠️ 近似词 | ⚠️ 已解析 | 医学联想 |
| lilt | ✅ 404 | ✅ 404 | ✅ 无匹配 | ❌ 371/1594 星仓库 | ⚠️ 已解析 | 高碰撞 |

### 第二轮候选（podcast / cast / fm / pod 显式元素）

| 名称 | pub.dev | Homebrew | App Store | GitHub | 域名 | 结论 |
|------|---------|----------|-----------|--------|------|------|
| **larkfm** | ✅ 404 | ✅ 404 | ✅ 无匹配 | ✅ 无仓库 | ✅ 未注册 | **强烈推荐** |
| **larkcast** | ✅ 404 | ✅ 404 | ✅ 无匹配 | ✅ 无仓库 | ✅ 未注册 | **强烈推荐** |
| **larkpod** | ✅ 404 | ✅ 404 | ✅ 无匹配 | ✅ 无仓库 | ✅ 未注册 | **强烈推荐** |
| **wrenfm** | ✅ 404 | ✅ 404 | ✅ 无匹配 | ✅ 无仓库 | ✅ 未注册 | **强烈推荐** |
| **finchfm** | ✅ 404 | ✅ 404 | ✅ 无匹配 | ✅ 无仓库 | ✅ 未注册 | **强烈推荐** |
| **humcast** | ✅ 404 | ✅ 404 | ✅ 无匹配 | ✅ 无仓库 | ✅ 未注册 | **强烈推荐** |
| minicast | ✅ 404 | ✅ 404 | ⚠️ 模糊匹配 | ⚠️ 0-1 星仓库 | ⚠️ 已解析 | 轻微碰撞 |
| lilcast | ✅ 404 | ✅ 404 | ⚠️ 模糊匹配 | ⚠️ 0 星仓库 | ⚠️ 已解析 | 轻微碰撞 |
| podfm | ✅ 404 | ✅ 404 | ⚠️ 模糊匹配 | ⚠️ 1 星仓库 | ⚠️ 已解析 | 过于通用 |
| wavecast | ✅ 404 | ✅ 404 | ⚠️ 模糊匹配 | ⚠️ 0-5 星仓库 | ⚠️ 已解析 | 中等碰撞 |
| tonpod | ✅ 404 | ✅ 404 | ✅ 无匹配 | ⚠️ 0 星仓库 | ⚠️ 已解析 | 轻微碰撞 |
| zenpod | ✅ 404 | ✅ 404 | ⚠️ 模糊匹配 | ❌ 37 星仓库 | ⚠️ 已解析 | 高碰撞 |
| wavepod | ✅ 404 | ✅ 404 | ⚠️ 有 WavePad | ⚠️ 0-1 星仓库 | ⚠️ 已解析 | 近似名碰撞 |
| tonecast | ✅ 404 | ✅ 404 | ⚠️ 模糊匹配 | ⚠️ 0 星仓库 | ⚠️ 已解析 | 轻微碰撞 |

### 最终推荐

**"lark" 家族**（全部无任何碰撞）：

1. **larkfm** — lark（云雀）+ fm（电台），复古广播意象，明亮
2. **larkcast** — lark + cast（播客），最直接自解释
3. **larkpod** — lark + pod（播客），简洁现代

**"lark" 意象优势**：
- 云雀（lark）= 晨歌，贴合播客场景（清晨、声音、发现）
- 短小、易记、易拼写、易发音
- 所有渠道完全干净
- 与 "tiny" 意象（小巧）保持精神一致，但避免了 "cast" 的直接碰撞

**备选**：
- **wrenfm** / **finchfm** — 其他鸟类意象，同样干净
- **humcast** — 柔和音频意象（轻哼），独特

## 执行计划

### 前置条件

- 用户确认目标名称（建议从 larkfm / larkcast / larkpod 三选一）
- 确认 Bundle ID 的 reverse-DNS 格式（建议 `dev.ztfer.<name>` 或 `com.ztfer.<name>`）

### 步骤

#### 1. 包名与 import 路径

```bash
# pubspec.yaml
name: <new-name>

# 全量替换 import
find lib test integration_test -name "*.dart" -exec sed -i '' 's|package:larkfm/|package:<new-name>/|g' {} +
```

#### 2. Bundle ID（各平台）

```bash
# Android
# android/app/build.gradle.kts
namespace = "<bundle-id>"
applicationId = "<bundle-id>"

# iOS
# ios/Runner.xcodeproj/project.pbxproj
PRODUCT_BUNDLE_IDENTIFIER = <bundle-id>;

# macOS
# macos/Runner/Configs/AppInfo.xcconfig
PRODUCT_BUNDLE_IDENTIFIER = <bundle-id>
```

#### 3. 显示名（各平台）

```bash
# Android
# android/app/src/main/AndroidManifest.xml
android:label="<display-name>"

# iOS
# ios/Runner/Info.plist
<key>CFBundleDisplayName</key>
<string><display-name></string>
<key>CFBundleName</key>
<string><display-name></string>

# macOS
# macos/Runner/Configs/AppInfo.xcconfig
PRODUCT_NAME = <display-name>

# Windows
# windows/runner/main.cpp
window.Create(L"<display-name>", ...)

# Linux
# linux/CMakeLists.txt
set(BINARY_NAME "<new-name>")
```

#### 4. 应用常量与日志

```dart
// lib/core/utils/app_constants.dart
static const String appName = '<Display-Name>';

// lib/core/utils/logger.dart
static const String _defaultTag = '<Display-Name>';
```

#### 5. 文档与仓库

```bash
# README
# README.md, README.zh-CN.md
# Tinycast → <New-Name>

# 仓库重命名（GitHub 自动重定向）
# Settings → Repository name → <new-name>
```

#### 6. 验证

```bash
flutter analyze   # 静态分析，要求零警告
flutter test       # 全量测试
```

### 不改动的部分

- Isar 数据库名（`lib/data/database/isar_service.dart:17`）
- SharedPreferences 键（`lib/core/utils/app_constants.dart:38,41,44`）
- 加密盐（`lib/data/services/file_storage_service.dart:308`）

这些标识符冻结，确保现有本地数据无需迁移。

## 风险与缓解

| 风险 | 缓解措施 |
|------|----------|
| 改名后 GitHub 旧链接失效 | GitHub 仓库重命名会自动重定向，无需额外处理 |
| 本地数据丢失 | 冻结存储标识符，不改数据库名/存储键/加密盐 |
| 新名称仍有未知碰撞 | 已核查 pub.dev / Homebrew / App Store / GitHub / 域名；商标需人工确认 |
| 未来发布时 App Store 名称冲突 | 建议在确定名称后立即在 App Store Connect 预留 |
| 用户习惯旧名称 | 本项目为个人 playground，无外部用户，影响为零 |

## 后续工作

1. 用户确认目标名称
2. 执行全量改名（预计 30 分钟）
3. 运行 `flutter analyze` + `flutter test` 验证
4. 提交 commit（`chore: rename TinyCast to <new-name>`）
5. （可选）在 App Store Connect / pub.dev 预留名称
6. 更新 `AGENTS.md` 中的项目描述

## 参考

- 对方项目：[abue-ammar/tinycast](https://github.com/abue-ammar/tinycast)
- 本项目仓库：[ZTfer/LarkFM](https://github.com/ZTfer/LarkFM)（`git remote -v` → `origin git@github.com:ZTfer/LarkFM.git`）
- Bundle ID：`studio.mellowbit.larkfm`（Android / iOS / macOS；原占位符 `com.example.tinycast`）
- 存储标识符位置：`lib/core/utils/app_constants.dart`, `lib/data/database/isar_service.dart`, `lib/data/services/file_storage_service.dart`
