# M4 验收矩阵勾选（摘自 A01–A45）

状态约定：`自动通过` / `集成待手工` / `待人工` / `未测`。  
证据列填写 commit、测试名或日志路径。完整定义见 [mvp_acceptance](../specs/2026-10-29_mvp_acceptance.md)。

| 用例 | 状态 | 证据 / 备注 |
|------|------|-------------|
| A01 双端构建 + 包测试 | 自动通过 | 见 `2026-11-16_m4_verification.md` 交付门 |
| A02 磁盘库重开 | 自动通过 | Infrastructure 持久化测试 |
| A03 保存失败回滚 | 自动通过 | 既有 store rollback 路径 |
| A04 打开失败恢复 | 自动通过 | `applicationServicesRetryAfterInjectedFailure` |
| A05 诊断导出脱敏 | 自动通过 | `diagnosticsExporterOmitsSecrets` |
| A06–A16 Feed/订阅 | 自动通过 / 集成待手工 | M2 记录 + 真实源手工 |
| A17–A26 播放/队列/资料库 | 自动通过 / 集成待手工 | M3 记录 |
| A27 本地搜索 | 自动通过 | `localTitleSearch…` / `searchServiceDropsStaleGeneration` |
| A28–A33 下载/对账/离线 | 自动通过 | `downloadCompletes…` / batch / cleanup 测试 |
| A34–A36 自动下载与清理 | 自动通过 | `downloadBatchDedupsAndAutoDownload…` / `cleanupProtects…` |
| A37 Settings 默认值 | 集成待手工 | Settings UI + UserDefaults keys |
| A38 系统外观 / i18n 骨架 | 集成待手工 | `Localizable.xcstrings` en/zh-Hans |
| A39–A43 辅助功能/恢复/性能 | 部分自动 | 性能预算已冻结于验证记录 |
| A44 七日试用 | 待人工 | [浸泡日记模板](m4_soak_diary_template.md) |
| A45 分发安装 | 待人工 | [安装与公证说明](m4_install_and_notarization.md) |

**MVP 完成判定**：上表除 A44/A45 外自动项已有证据；A44/A45 由负责人勾选后确认。
