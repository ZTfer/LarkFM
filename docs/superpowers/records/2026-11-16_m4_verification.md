# M4 离线、资料库与 MVP 收口 — 验证记录

- 阶段：M4-01～M5 + M4b 产物（自动门）；A44/A45 待人工
- 日期：2026-11-16
- 工作区：`apps/apple`、`docs/superpowers`

## 工具链 / 系统

- Xcode / Swift：与本机交付门输出一致（见下方命令）
- 最低系统：iOS 17.6 / macOS 14.6
- 构建配置：Debug（交付门）；安装说明见公证文档

## 已完成任务

- M4-01：本地标题搜索（中文子串 / 拉丁大小写无关）、代次取消、侧栏 Search UI
- M4-02/03：SchemaV6 `DownloadAssetRecord` / `DownloadJobRecord`；状态机；Application Support 相对路径；启动对账；本地优先播放
- M4-04：批量去重；刷新成功后差集自动下载（首次订阅不触发；无 pubDate 跳过；暂停不被覆盖）
- M4-05：`CleanupService` 四种范围 + 确认估算；保护当前播放与活动任务
- M4b：Settings、en/zh-Hans String Catalog 骨架、诊断导出（脱敏）
- M4b 人工清单：浸泡日记模板、安装/公证说明、验收矩阵勾选表

## 自动检查

| 命令 | 关键结果 | 退出码 |
|------|----------|--------|
| `swift test --package-path apps/apple/Packages/LarkFMCore` | `Test run with 17 tests … passed` | 0 |
| `swift test --package-path apps/apple/Packages/LarkFMInfrastructure` | `Test run with 41 tests … passed` | 0 |
| `xcodebuild … LarkFM-macOS … build` | `** BUILD SUCCEEDED **` | 0 |
| `xcodebuild … LarkFM-iOS … build` | `** BUILD SUCCEEDED **` | 0 |

未改 `apps/desktop/`，未跑 Flutter 门。

## 性能预算（冻结）

代表环境：开发机 macOS（本记录写入日），合成库 **10 feeds × 100 episodes**（自动化基线；100×1000 全量可按同一脚本扩跑后回填）。

| 指标 | 实测（约） | 冻结预算 |
|------|------------|----------|
| 打开临时磁盘库 | ~22.4 ms | ≤ 200 ms |
| 种子写入（10×100） | ~0.31 s | ≤ 2.0 s |
| `listSubscriptions` | ~1.2 ms | ≤ 50 ms |
| 首屏分页 50 集 | ~1.4 ms | ≤ 50 ms |
| 本地标题搜索（limit 50） | ~17.4 ms | ≤ 150 ms（10×100）；≤ 800 ms（100×1000 回填前暂用） |

预算含余量；回归时若连续超预算需记入已知问题并优化查询/索引。

## 手工（待执行）

见 [m4_soak_diary_template.md](m4_soak_diary_template.md)、[m4_install_and_notarization.md](m4_install_and_notarization.md)、[m4_acceptance_matrix.md](m4_acceptance_matrix.md)。

## 遗留

- A44 七自然日试用：待人工日记回填
- A45 公证/分发：待证书与账号
- 在线目录搜索与后台远程下载：M5

## 退出条件

**自动门与 M4a/M4b 代码产物：通过（以交付门实跑为准）。**  
宣称「MVP 完成」仅在 A44/A45 人工勾选后由负责人确认。
