# Linux MyGo E1 验证记录

- 日期：2026-11-16
- 范围：`apps/linux-mygo` E1 最早体验（最小播放、进度、重启续播）
- 开发机：darwin/arm64，Go 1.27.4，MyGo v0.9.1

## 交付内容

- Schema v3：`episode_states`；删除播客时一并清理进度
- `playback.Controller`：Play / Pause / Seek / Tick（5s 节流）/ RestoreMostRecent（暂停、不自动播）
- `FakeEngine` 单测；生产 `MyGoEngine`（本地文件或 HTTP 下载后经 MyGo audio 解码）
- UI：剧集「播放」、底部播放器条（暂停/继续、±15s）；播放中 `c.After` 刷新进度

## 命令与结果

```bash
cd apps/linux-mygo
CGO_ENABLED=0 go test ./...
# Test run: 23 passed；退出码 0

go tool mygo vet .
# 退出码 0
```

## 已知缺口

- Linux 实机 / 真实音频解码与媒体键未验。
- 尚无队列、连续播放、睡眠（L3）。
- HTTP enclosure 先整文件下载再播，大文件体验粗糙（L4 流式/本地下载后可替换）。
