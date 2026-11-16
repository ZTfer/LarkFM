# LarkFM Linux (MyGo) 功能迁移计划

- 日期：2026-11-16
- 状态：L0–L3 已在开发机落地（Feed + 播放续播 + 队列/睡眠/收藏历史）；Linux 实机验收后置。不阻塞 Apple MVP。
- 代码落点：`apps/linux-mygo/`
- 产品规则：[MVP 范围](../specs/2026-10-29_mvp_scope.md) F01–F14（Linux 系统集成替换 F12）
- 契约：`packages/contracts/**/native-v1`
- 参考实现：`apps/desktop`（Flutter）、`apps/apple`（行为与边界）；**禁止**逐行移植 Dart / Swift UI
- MyGo 播放模式参考：[egoist/mygo-music](https://github.com/egoist/mygo-music)（AGPL；只学 `internal/player` 与 Now Playing，不抄代码、不移植插件/歌词产品层）——详见 `apps/linux-mygo/README.md`「播放栈参考」

## 1. 目标与原则

在 Linux 上用 MyGo 交付与 macOS MVP **行为对齐**的本地播客客户端：订阅、刷新、播放续播、队列、下载、搜索、设置与故障恢复；联网账号同步在本地闭环后单独阶段接入。

| 原则 | 含义 |
|------|------|
| 契约驱动 | Feed / 行为 / 同步夹具先绿再扩 UI；不发明第二套身份规则 |
| 独立实现 | 各端自有 schema、播放器、下载器；只共享协议与黄金用例 |
| 非数据迁移 | 不从 Flutter Isar 导入用户库；用户在 Linux 端重新订阅或日后靠云同步汇合 |
| 壳与业务分离 | MyGo 只做窗口/UI/桌面 API；DB、同步、长音频在 `internal/` |
| 分阶段可验证 | 每阶段有退出条件与手工脚本；未达成不宣称功能可用 |
| 相对 Apple 后置 | 本计划可文档先行；完整工程投入建议在 Apple E1/M3 规则稳定之后 |

「迁移」= **按产品能力清单在 Linux 端重建**，不是把 `apps/desktop` 编译到 MyGo。

## 2. 技术基线（启动时冻结）

| 项 | 决策 | 待启动验证 |
|----|------|------------|
| UI | MyGo 原生 `ui` 为首选 | 长列表虚拟化、输入法、无障碍是否够用；不够再评估 Web 窗口 |
| DB | SQLite + 显式 migration | 选定驱动（优先纯 Go）与迁移工具 |
| 播放 | 待定 | 媒体键、休眠/唤醒、本地文件与 HTTP 流、进度精度 |
| 凭证 | Secret Service / keyring | 无 keyring 时的降级策略（仅内存 + 明确提示） |
| 打包 | deb/rpm + desktop entry；可选 Flatpak 后置 | 运行时依赖：GTK3；纯原生 UI 可不强制 WebKitGTK |
| 最低环境 | x64/arm64 常见发行版各一台 | Ubuntu LTS + Fedora 或 Arch 之一 |

不在此阶段锁定具体 Go module 版本号；L0 工具链任务中写入 `apps/linux-mygo/README.md`。

## 3. 能力对照与优先级

来源：MVP F01–F14。Linux 将 F12 改为桌面集成；账号同步单独 L6。

| ID | 能力 | 参考来源 | Linux 阶段 | 备注 |
|----|------|----------|------------|------|
| F01 | RSS 添加与预览 | 契约 + Apple/Flutter | L2 | 四步流程；预览取消零副作用 |
| F02 | 订阅生命周期 | 同上 | L2 | 去重、取消、重订、显式删除 |
| F03 | 刷新与更新 | 同上 | L2 | 合并请求、部分失败、进程内定时 |
| F04 | 浏览与详情 | 同上 | L2 | 分页、空状态、HTML 简介消毒 |
| F05 | 播放与续播 | behavior 夹具 | L3 / E1 | 全局播放器；重启恢复暂停位 |
| F06 | 队列与连续播放 | 同上 | L3 | 整队列事务重排 |
| F07 | 完成与睡眠 | 同上 | L3 | |
| F08 | 收藏与历史 | 同上 | L3 | |
| F09 | 本地搜索 | MVP | L4 | 标题子串；可用 SQLite LIKE/FTS |
| F10 | 手动下载 | MVP | L4 | 队列、暂停/恢复/取消、对账 |
| F11 | 自动下载与清理 | MVP | L4 | |
| F12′ | Linux 桌面集成 | 替换 macOS F12 | L3–L5 | 媒体键、菜单、快捷键、通知、托盘（可选） |
| F13 | 设置、语言、a11y | MVP | L5 | 简中/英语；无应用内主题持久化 |
| F14 | 数据与故障恢复 | MVP | L1 / L5 | 打不开库可重试；不自动删库 |
| — | 账号与跨设备同步 | M6 / sync native-v1 | L6 | 依赖协议冻结与后端 |
| — | 目录发现 / OPML / 主题 | 后置或不纳入 | 不做（首版） | 与 macOS MVP 一致 |

Flutter 多出但非 MVP 的能力（若有）默认不迁；以 F 矩阵为准。

## 4. 阶段与依赖

```text
L0 工程壳 ──► L1 持久化 ──► L2 Feed ──► E1 体验切片
                              │            │
                              └────► L3 收听 ◄─┘
                                       │
                                       ▼
                                     L4 离线
                                       │
                                       ▼
                                     L5 收口
                                       │
                                       ▼
                                     L6 联网（后置）
```

| 阶段 | 交付 | 依赖 | 退出条件 |
|------|------|------|----------|
| **L0** 工程壳 | `go.mod`、MyGo 空窗、目录约定、本地交付门 | 骨架目录 | **已完成（2026-11-16）**：`CGO_ENABLED=0 go test ./...` 通过；`go tool mygo build` 在 darwin/arm64 产出 `LarkFM.app`；Linux GTK 开窗后置 |
| **L1** 持久化 | SQLite schema v1、仓储接口、不可变快照边界、恢复壳 | L0 | **已完成（2026-11-16）**：磁盘重开、取消/重订、注入失败重试不丢库；`go test` / `mygo vet` 绿 |
| **L2** Feed 闭环 | 解析器 + F01–F04；执行 feeds native-v1 夹具 | L1 + 契约夹具 | **已完成（2026-11-16）**：基础/错误夹具绿；预览零写入；确认/刷新/取消/删除；UI 壳可操作；困难样本（alias/GUID 升级）后置补强 |
| **E1** 最早体验 | L2 + 最小播放/进度/重启续播 | L2 稳定身份 | **已完成（2026-11-16）**：schema v3 episode_states；暂停即写；启动恢复暂停位不自动播；FakeEngine 单测 + MyGo audio 引擎 |
| **L3** 收听闭环 | F05–F08、媒体键与基础菜单 | E1 | **已完成（2026-11-16）**：schema v4 队列/收藏/历史/设置；连续播放消费队列；睡眠（本集结束/分钟）阻断下一集；Now Playing + Space；MPRIS/完整菜单后置 |
| **L4** 离线 | F09–F11、启动对账 | L3 | **已完成（2026-11-16）**：schema v5 jobs/assets；本地标题搜索；下载队列暂停/恢复/取消；启动对账；按播客自动下载；清理保护当前播放与活动任务 |
| **L5** 收口 | F13–F14、打包、a11y 抽查、性能基线 | L4 | **已完成（2026-11-16）**：设置持久化与设置页；倍速/跳过/进程内自动刷新；i18n 壳文案；诊断导出；packaging 说明与验收记录；真实 deb/rpm 与 GTK 开窗记缺口 |
| **L6** 联网 | Auth、同步引擎、冲突用例 | L5 + sync 规格冻结 | **已完成（2026-11-16）**：从 Flutter 冻结 sync/native-v1；邮箱登录；schema v6 映射/墓碑；pull/push 引擎 + scheduler；Mock 黄金用例绿；实机双端联调与完整 PostgREST merge 仍可加深 |

### 4.1 L0–L1 任务拆解

| 任务 | 动作 | 验证 |
|------|------|------|
| L0-01 | 冻结 Go / MyGo CLI 版本；`mygo init` 或手工 `go.mod` 接入 | README 记录版本；空窗启动 |
| L0-02 | 搭好 `cmd` / `internal` / `ui` 边界；禁止 UI 直接 import 驱动细节 | 包依赖图检查（文档或 go list） |
| L0-03 | packaging 占位：desktop entry、依赖说明（GTK3） | 文档完整即可 |
| L1-01 | Feed/Subscription 最小表 + migration | 磁盘重开测试 |
| L1-02 | 仓储接口在 `internal/core`，实现在 `persistence` | 表驱动单测 |
| L1-03 | 库损坏/锁失败 UI 入口 | 注入失败可重试，不删库 |

### 4.2 L2 / E1

| 任务 | 动作 | 验证 |
|------|------|------|
| L2-01 | URL/FeedKey/EpisodeKey 与错误语义对齐契约向量 | 向量测试 |
| L2-02 | HTTP 抓取 + XML 归一化 | feeds 夹具 |
| L2-03 | 添加预览确认纵向 + 列表详情 | 预览取消零订阅；并发去重 |
| L2-04 | 刷新协调器 | 过期响应不覆盖；单源失败保留旧数据 |
| L2-05 | 取消 / 重订 / 删除 | 与 MVP 规则表一致 |
| E1-01 | 最小播放器适配 + EpisodeState 进度 | 暂停退出后恢复位置 |

### 4.3 L3–L5 / L6（进入阶段再拆短任务）

- **L3**：队列事务、睡眠阻断下一集、收藏/历史聚合、MyGo `NowPlaying` 媒体键（对照 mygo-music `Player.New` / `sync` / `announce`）、应用菜单与快捷键。
- **L4（已完成）**：下载队列状态机、相对路径存储、启动文件对账、自动下载策略、清理保护、本地搜索 UI。播放侧已对齐 mygo-music 可借鉴项（异步 Load/OnEnd、Warm 预取、NowPlaying、单实例+托盘、aac/mp4/flac、playback-cache LRU）；fade/插件/歌词不做。
- **L5（已完成）**：设置项持久化、i18n、辅助功能抽查说明、packaging 文档、ListEpisodes 基线测试与验收记录；deb/rpm 需 Linux 构建机。
- **L6（已完成骨架）**：`sync/native-v1` 从 Flutter 冻结；HTTP Auth + FileSessionStore；Engine/Scheduler/MockRemote；本地 cloud map + tombstone；设置页账号区。完整字段 merge 与实机 PostgREST 可后续加深。

## 5. 明确不迁 / 不做

| 项 | 原因 |
|----|------|
| Flutter Isar → SQLite 数据搬家 | 身份与 schema 均已重建；成本高且易脏 |
| HOCON / 应用内主题 | MVP 不纳入；跟随系统外观 |
| 复制 Flutter 路由与 Riverpod 结构 | Go 侧自有装配；只对齐行为 |
| 与 Apple 共享二进制库或 FFI 内核 | 架构明确各端独立实现 |
| 首版 Flatpak/Snap 沙盒精细权限 | L5 可选评估；不阻塞 deb/rpm |
| 目录搜索、OPML、付费源 | 与 macOS MVP 后置项一致 |

## 6. 验收与记录

每阶段交付记录至少包含：

1. git 版本与日期  
2. 所跑命令与退出码（`go test`、夹具跑法、打包命令）  
3. 手工脚本结果（E1 / 断网下载等）  
4. 已知缺口（不把计划勾选当作通过）

建议记录路径：`docs/superpowers/records/YYYY-MM-DD_linux_mygo_Lx.md`。

功能 parity 可在 `packages/contracts/parity/` 增加 Linux 行（启动实现后维护）。

## 7. 与仓库其他端的关系

| 端 | 关系 |
|----|------|
| `apps/apple` | 产品规则与契约的主执行者；Linux 跟契约，不跟 SwiftData |
| `apps/desktop` | 功能与边界参考；Linux 不维护 Flutter 交付门 |
| `apps/android` / Windows | 同级后续原生端；同步阶段共用后端协议 |
| `packages/contracts` | 唯一跨端行为真源 |
| [egoist/mygo-music](https://github.com/egoist/mygo-music) | MyGo 播放/桌面集成模式参考（AGPL）；产品语义仍以契约为准 |

架构总表中 Linux 原为「暂无首发计划」；本计划将其升级为 **试验线骨架 + 分阶段迁移路线**，仍不替代 Apple 优先级。

## 8. 近期可执行下一步（人工确认后）

1. 配置真实 `SUPABASE_URL`/`SUPABASE_ANON_KEY`，与 Flutter 同账号双端冒烟同步。  
2. 将 `MockRemote` 替换为真实 PostgREST 客户端并补全六表 merge/push 字段映射。  
3. Linux 构建机产出 deb/rpm；GTK 实机开窗全路径冒烟。

L0–L6 代码门已在开发机通过；实机同步与可安装包仍为显式缺口。
