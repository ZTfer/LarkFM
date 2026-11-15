# M1 验证记录

- 阶段：M1 工程与持久化基础
- 日期：2026-11-15
- 工作区：`apps/apple` M1 落地（双 target、两包、SwiftData 样例、恢复壳）

## 工具链 / 系统

- Xcode 27.2 (27B52)
- Apple Swift 6.4.2；工程 `SWIFT_VERSION=6.0`
- 最低系统：iOS 17.6 / macOS 14.6
- 构建配置：Debug
- 设备：本机 macOS；iOS generic Simulator

## 已完成任务

- M1-01 工具链核对与 README 记录
- M1-02 `LarkFM-macOS` / `LarkFM-iOS` 双入口
- M1-03 `LarkFMCore` / `LarkFMInfrastructure` 本地包
- M1-04 SchemaV1 + `@ModelActor` 订阅样例（写入→重开→去重）
- M1-05 `ApplicationServices` + 存储失败恢复壳（可重试、不删库）
- M1-06 原生命令、Apple agent 规则、AGENTS 路由、本记录

## 自动检查

| 命令 | 关键结果 | 退出码 |
|------|----------|--------|
| `swift test --package-path apps/apple/Packages/LarkFMCore` | `Test run with 4 tests in 0 suites passed` | 0 |
| `swift test --package-path apps/apple/Packages/LarkFMInfrastructure` | `Test run with 4 tests in 0 suites passed` | 0 |
| `xcodebuild … -scheme LarkFM-macOS -destination 'platform=macOS' build` | `** BUILD SUCCEEDED **` | 0 |
| `xcodebuild … -scheme LarkFM-iOS -destination 'generic/platform=iOS Simulator' build` | `** BUILD SUCCEEDED **` | 0 |

本次会话未修改 `apps/desktop/`，未跑 Flutter 交付门。

## 手工验收

- macOS / iOS 空壳可构建；共享 `Features/Shared` 无 AppKit。
- 注入 `forceOpenFailure` 时 `ApplicationServices` 进入 unavailable，重试可恢复（自动化覆盖）。
- 磁盘样例：临时 store 写入两次同一 URL → 仅一条订阅；关闭后重开仍在（自动化覆盖）。

## 遗留问题 / 下一步

- Feed 身份仍为 M1 占位归一化；完整 native-v1 契约与解析器属 M2-01/M2-02。
- 尚无正式 UI Test scheme destination 矩阵记录；M1 以包测试 + 双端 build 为主。
- 下一步：M2-01 冻结 `packages/contracts/feeds/native-v1` 身份与错误契约。

## 退出条件

**通过** — 双入口可构建、两包测试通过、磁盘重开与失败重试有自动证据、命令与文档已落地。
