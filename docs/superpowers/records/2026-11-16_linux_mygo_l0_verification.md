# Linux MyGo L0 验证记录

- 日期：2026-11-16
- 范围：`apps/linux-mygo` L0 工程壳
- 开发机：darwin/arm64，Go 1.27.4，MyGo v0.9.1

## 命令与结果

```bash
cd apps/linux-mygo
CGO_ENABLED=0 go test ./...
# 2 passed in 10 packages；退出码 0

go tool mygo vet .
# 退出码 0

go tool mygo build
# Built LarkFM 0.1.0；build/darwin-arm64/LarkFM.app + dmg；退出码 0
```

## 已知缺口

- 尚未在 Linux（GTK 3）实机开窗或打 deb/rpm；由后续 Linux 测试机补验。
- 产品功能（Feed / 播放等）未开始；下一阶段为 L1 SQLite。
