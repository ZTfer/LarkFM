# 共享契约

Apple、Windows、Android 原生客户端共同遵守的文本与数据契约。这里不包含跨语言运行时代码，只存放 schema 说明、协议、样本与用例。旧 Flutter 仅作功能逻辑参考，不要求执行新契约。

```text
packages/contracts/
├── feeds/native-v1/     # RSS 规则、样本、完整期望输出或错误（M2-01 起）
├── behavior/native-v1/  # 播放、队列与订阅业务黄金用例（e1 与 m3 已入库）
├── api/native-v1/       # 联网阶段 OpenAPI/JSON Schema（目录尚未创建）
├── sync/native-v1/      # Flutter 派生的同步行为冻结（L6）；见 SPEC.md
└── parity/              # 功能矩阵与平台差异
```

## sync/native-v1

入口：[sync/native-v1/SPEC.md](sync/native-v1/SPEC.md)。行为从现有 Flutter `SyncService` 冻结；Linux MyGo L6 用 mock remote 执行 `cases/`。不要求旧 Flutter 跑这些文件。

## feeds/native-v1

入口：[feeds/native-v1/SPEC.md](feeds/native-v1/SPEC.md)。夹具与向量由 Apple 测试执行；后续原生端接入同一组用例。

设计见 [全原生客户端技术方案](../../docs/superpowers/specs/2026-10-29-native-platform-architecture.md)。`native-v1` 是新客户端契约，历史提案的旧同步 v1 不再自动继承。
