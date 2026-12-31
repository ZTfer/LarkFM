# 订阅与刷新验收

对照 macOS 资料库中的播客订阅与刷新。这里的 subscription 指播客订阅，不是支付或 IAP。

先读 [AGENTS.md](../../../AGENTS.md) 和 [验收手册](../roles/verifier.md)。不要改登录、账号或 `SettingsView.swift`。

## 界面与标识

| 控件 | accessibilityIdentifier | 现有可见文案 |
|------|-------------------------|--------------|
| 侧栏资料库 | `larkfm.sidebar.library` | Library |
| 资料库容器 | `larkfm.library.root` | |
| 资料库列表 | `larkfm.library.list` | |
| 空状态 | `larkfm.library.empty` | No Podcasts |
| 添加播客 | `larkfm.library.add` | Add Podcast |
| 资料库菜单 | `larkfm.library.actions` | Library Actions |
| 全部刷新 | `larkfm.library.refreshAll` | Refresh All |
| 刷新中 | `larkfm.library.refreshing` | Refreshing Podcasts… |
| 刷新结果 | `larkfm.library.feedback` | new episodes / refreshed / failed |
| 播客行 | `larkfm.library.podcast` | 播客标题 |
| 播客操作 | `larkfm.library.podcast.actions` | Podcast Actions |
| 单档刷新 | `larkfm.subscriptions.refresh` | Refresh |
| 批量下载 | `larkfm.subscriptions.batchDownload` | Select Episodes to Download… |
| RSS 输入 | `larkfm.addFeed.rss` | RSS URL |
| 预览 | `larkfm.addFeed.preview` | Load Preview |
| 确认订阅 | `larkfm.addFeed.subscribe` | Subscribe |

完整应用 scheme 是 `LarkFM-macOS`。`StorageUITests` 不启动资料库，不能代替本页验收。

## 命令

```bash
swift test --package-path apps/apple/Packages/LarkFMCore
swift test --package-path apps/apple/Packages/LarkFMInfrastructure
xcodebuild -project apps/apple/LarkFM.xcodeproj -scheme LarkFM-macOS -destination "platform=macOS" build
```

有可用 RSS 与桌面会话时，启动应用并录屏：

```bash
bash scripts/record_ui_evidence.sh start <task> subscriptions
# 订阅、刷新、查看结果
bash scripts/record_ui_evidence.sh stop <task> subscriptions
```

本地 RLS 与迁移用：

```bash
bash scripts/verify_supabase_local.sh
```

禁止对生产库执行，禁止 `supabase db push`。

## 用户路径

1. 打开 `LarkFM-macOS`。空库时应看到 `larkfm.library.empty` 和 Add Podcast。
2. 用 RSS 预览并 Subscribe。成功后资料库出现该播客。
3. 打开 Library Actions，执行 Refresh All。应出现刷新中或结果反馈。
4. 打开播客操作菜单，执行 Refresh。该行可显示更新中，结束后列表仍在。
5. 取消订阅只停止刷新和自动下载，不应当作支付流程。

没有可用 Feed 或桌面会话时，至少完成包测试与 `LarkFM-macOS` 构建，并在证据中写明未跑的 UI 步骤。

## 通过条件

1. 上列 Swift 测试与 macOS 构建退出码为 0。
2. 订阅成功后播客出现在 Library，标识可定位。
3. Refresh All 与单档 Refresh 有进行中或结果反馈，失败时有 Retry。
4. 退订确认文案说明保留下载、队列、收藏和进度。
5. 涉及同步 SQL 时，`verify_supabase_local.sh` 退出码为 0，且测试事务已 rollback。
6. UI 改动有录屏。

## 失败条件

- 把播客 subscription 误判为支付
- 刷新无反馈，或失败后无法重试
- 退订删除了应保留的本地下载或进度
- 对生产库跑迁移或 RLS 测试
- 缺少命令证据或 UI 录屏
