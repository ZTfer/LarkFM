# 存储页验收

对照 macOS 存储页（侧栏 **Storage**，界面标题 Storage，代码选择为 downloads）。当前自动化入口是独立沙盒宿主 `StorageHost`，不是用户资料库。

先读 [AGENTS.md](../../../AGENTS.md) 和 [验收手册](../roles/verifier.md)。

## 界面与标识

| 控件 | accessibilityIdentifier | 现有可见文案 |
|------|-------------------------|--------------|
| 存储页容器 | `larkfm.storage.root` | |
| 用量标题 | `larkfm.storage.total` | 总字节数 |
| 用量分区 | `larkfm.storage.header` | Audio / Image / Others |
| 单集 / 播客切换 | `larkfm.storage.mode.episodes` / `larkfm.storage.mode.podcasts` | Episodes / Podcasts |
| 编辑 | `larkfm.storage.edit` | Edit |
| 全选 | `larkfm.storage.selectAll` | Select All |
| 删除 | `larkfm.storage.delete` | Delete |
| 完成 | `larkfm.storage.done` | Done |
| 清理菜单 | `larkfm.storage.cleanup` | Clean Up… |
| 空状态 | `larkfm.storage.empty` | No downloaded episodes |
| 单集播放 | `larkfm.episode.play` | Play / Pause |
| 单集更多 | `larkfm.episode.more` | More |

宿主额外按钮：`larkfm.storageHost.downloadAnother`、`larkfm.storageHost.cacheArtwork`。

旧测试仍可用英文按钮标题点击。新断言优先用上表标识。

## 命令

在仓库根目录、已登录的 macOS 桌面：

```bash
xcodebuild -project apps/apple/LarkFM.xcodeproj -scheme StorageUITests -destination "platform=macOS" test
```

需要完整应用时再构建：

```bash
xcodebuild -project apps/apple/LarkFM.xcodeproj -scheme LarkFM-macOS -destination "platform=macOS" build
```

录屏：

```bash
bash scripts/record_ui_evidence.sh --check
bash scripts/record_ui_evidence.sh start <task> storage
# 走完下面的用户路径
bash scripts/record_ui_evidence.sh stop <task> storage
```

把命令输出、退出码和 `.mov` 写入 `.agent-runs/<task>/`。

## 通过条件

1. `StorageUITests` 退出码为 0。至少覆盖：混合多选、播客内清理、封面缓存刷新用量，以及标识驱动的模式切换 / 编辑 / 清理菜单。
2. 存储页能看到 `larkfm.storage.total`，Audio / Image / Others 与列表一致。
3. 切换 Podcasts 后能进入播客分组；返回后单集仍在，除非本步执行了确认删除。
4. Edit → Select All 后出现已选数量；Done 退出编辑且不删除文件。
5. Clean Up… 列出 Clear Artwork Cache…、Keep Newest 5/10 Downloads…、Remove Played Downloads…。取消确认框后文件仍在。
6. 确认清理后，只去掉确认范围内的下载；受保护项保留。
7. UI 改动必须有录屏，覆盖操作过程和结果状态。

## 失败条件

- 测试失败、缺少日志或退出码
- 标识缺失导致无法稳定定位关键控件
- 取消清理却删除了文件，或确认后删错范围
- 无录屏却宣称 UI 验收通过

缺桌面会话或 `screencapture -v` 失败时，记为无法判断，标 Needs Human，不得改写成通过。
