# Linux MyGo L2 验证记录

- 日期：2026-11-16
- 范围：`apps/linux-mygo` L2 Feed 闭环（解析、预览确认、刷新、取消/删除）
- 开发机：darwin/arm64，Go 1.27.4，MyGo v0.9.1

## 交付内容

- `EpisodeKey` / `ParsedFeed`；RSS 2.0 解析对齐契约夹具（basic、error-html/atom/malformed、unidentifiable）
- HTTP Fetcher（超时与体积上限）+ PreviewService（预览不写库）
- Schema v2：`episodes` 表；ConfirmSubscribe / ApplyRefresh / DeletePodcast / ListEpisodes
- RefreshCoordinator：同 feed 合并请求、代次作废过期 apply
- UI：添加预览确认、订阅列表、打开剧集、刷新 / 取消订阅 / 删除

## 命令与结果

```bash
cd apps/linux-mygo
CGO_ENABLED=0 go test ./...
# 全部通过；退出码 0

go tool mygo vet .
# 退出码 0
```

## 已知缺口

- Linux 实机对真实 RSS / GTK 开窗未在本记录验证。
- FeedAlias、GUID 升级、签名 enclosure 变化等 M2-06 困难样本未全覆盖（可在后续 L2 补强）。
- 播放续播见 E1 记录（同日）。
