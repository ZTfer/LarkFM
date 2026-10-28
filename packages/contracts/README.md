# 共享契约

Apple、Android、Desktop 三端共同遵守的文本与数据契约。这里不包含跨语言运行时代码，只存放 schema 说明、协议、样本与用例。

```text
packages/contracts/
├── schema/   # Supabase schema 说明、OpenAPI 快照、字段映射
├── sync/     # 同步协议 v1 与黄金用例
├── feeds/    # RSS / OPML 样本与期望归一化 JSON
└── parity/   # 功能矩阵与平台差异
```

目录当前为占位。同步协议与用例格式见 [Monorepo 设计](../../docs/superpowers/specs/2026-10-22-native-monorepo-design.md) 第 3 节。
