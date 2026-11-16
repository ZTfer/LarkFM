# Linux MyGo L3 验证记录

- 日期：2026-11-16
- 范围：`apps/linux-mygo` L3 收听闭环（队列、连续播放、睡眠、收藏、历史、系统媒体控制）
- 开发机：darwin/arm64，Go 1.27.4，MyGo v0.9.1

## 交付内容

- Schema v4：`queue_entries` / `favorites` / `listening_history` / `app_settings`
- 删除播客时清理队列/收藏/历史/进度
- `Controller`：连续播放出队、睡眠本集结束/分钟阻断、历史写入
- UI：资料库 / 队列 / 收藏 / 历史；剧集下一首/队尾/收藏；连续播放与睡眠控件；Space 播停
- MyGo `NowPlaying` 媒体键（Play/Pause/Seek/Next）

## 命令与结果

```bash
cd apps/linux-mygo
CGO_ENABLED=0 go test ./...
# 27 passed；退出码 0

go tool mygo vet .
# 退出码 0
```

## 已知缺口

- Linux 实机 MPRIS/媒体键未验；应用菜单条后置。
- 队列拖拽重排 UI 未做（仓储 `Move` 已具备）。
- 尚无本地搜索与下载（L4）。
