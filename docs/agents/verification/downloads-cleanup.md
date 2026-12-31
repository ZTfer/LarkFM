# 下载与清理验收

对照单集下载、进行中任务，以及存储页清理。存储页用量与模式切换见 [storage.md](storage.md)。

先读 [AGENTS.md](../../../AGENTS.md) 和 [验收手册](../roles/verifier.md)。

## 界面与标识

| 控件 | accessibilityIdentifier | 现有可见文案 |
|------|-------------------------|--------------|
| 存储页 | `larkfm.storage.root` | |
| 进行中下载 | `larkfm.downloads.active` | |
| 暂停 / 继续 / 取消 | `larkfm.downloads.pause` / `.resume` / `.cancel` | Pause / Resume / Cancel |
| 批量下载页 | `larkfm.downloads.batch` | Select Episodes to Download |
| 提交批量下载 | `larkfm.downloads.batch.submit` | Download Selected |
| 清理菜单 | `larkfm.storage.cleanup` | Clean Up… |
| 编辑删除 | `larkfm.storage.delete` | Delete |
| 清理报告 | `larkfm.storage.report` | Removed … skipped … freed … |
| 详情下载 | `larkfm.episode.detail.download` | Download / Remove Download |
| 播放条 | `larkfm.player.bar` | |
| 播放 / 暂停 | `larkfm.player.playPause` | Play / Pause |

`StorageHost` 预置一条 Test Episode 下载，并提供 `larkfm.storageHost.downloadAnother`。

## 命令

```bash
swift test --package-path apps/apple/Packages/LarkFMInfrastructure
xcodebuild -project apps/apple/LarkFM.xcodeproj -scheme StorageUITests -destination "platform=macOS" test
```

完整应用中的下载入口在播客菜单 **Select Episodes to Download…** 和单集详情下载按钮。有桌面会话时录屏：

```bash
bash scripts/record_ui_evidence.sh start <task> downloads
# 下载、暂停或清理，并核对结果
bash scripts/record_ui_evidence.sh stop <task> downloads
```

## 用户路径

1. 在 `StorageHost` 中确认 Test Episode 已出现在存储列表。
2. 点 Download another episode，列表出现 New Episode。
3. Edit → Select All → Delete → 确认 Clean Up。对应文件从列表消失。
4. Clean Up… → Clear Artwork Cache…，确认后封面用量下降，音频下载仍在。
5. 若任务改了完整应用下载：从播客批量下载或单集详情下载，必要时 Pause / Resume / Cancel。
6. 正在播放或传输中的文件应被保护，清理报告计入 skipped。

## 通过条件

1. Infrastructure 测试与 `StorageUITests` 退出码为 0。
2. 新下载出现在存储列表；确认删除后目标项消失。
3. 清理确认框给出大约文件数、体积和 Protected 数量。取消则不删。
4. 清理报告可关闭。受保护文件不被删。
5. 播放中的下载不会被这次清理误删。
6. UI 改动有录屏，覆盖下载或清理的过程和结果。

## 失败条件

- 确认后删除了范围外或仍受保护的文件
- 取消确认却发生删除
- 进行中任务无法暂停、继续或取消（若本任务改了这些控件）
- 缺少测试日志、退出码或录屏
