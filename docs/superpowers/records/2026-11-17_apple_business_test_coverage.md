# Apple 业务逻辑自动化覆盖矩阵

- 日期：2026-11-17
- 范围：`LarkFMCore` / `LarkFMInfrastructure` 包测（不含 UI / 真机双端 / A44–A45）
- 对照：`packages/contracts/sync/native-v1/SPEC.md`、MVP A01–A45 可自动化子集

## 覆盖矩阵

| 用例 / 规则 | 关联 | 测试 |
|-------------|------|------|
| Sync 字段名 / `_changedSince` / LWW / `fk:` itunes | SPEC 字段表 | `SyncConflictAndCodecTests` |
| podcast/episode push 字段 | SPEC / Flutter mappers | `SyncLocalBridgeFieldTests` |
| favorite 镜像删除、订阅 tombstone + last_pushed | SPEC 冲突边界 | `SyncLocalBridgeFieldTests` |
| podcast/episode merge LWW | SPEC LWW | `SyncLocalBridgeMergeTests` |
| history → EpisodeState | SPEC playback_history | `SyncLocalBridgeMergeTests` |
| queue position local-wins / 新项入队 | SPEC queue | `SyncLocalBridgeMergeTests` |
| favorite 空 pull 镜像删除 | SPEC favorites | `SyncLocalBridgeMergeTests` |
| push `_changedSince` 过滤 | SPEC | `SyncLocalBridgeMergeTests` |
| apply*PushResults / subscription push note | SPEC | `SyncLocalBridgeMergeTests` |
| SyncEngine 顺序 / −2m / pull 失败 / tombstone 删除 | SPEC cycle | `SyncEngineContractTests` |
| merge 失败不阻 push、不推进 cursor；clearUserSyncState | SPEC cycle | `SyncEngineGapTests` |
| SyncScheduler debounce / syncNow / periodic | SPEC triggers | `SyncSchedulerAndJSONCodecTests` / `SyncEngineGapTests` |
| PostgREST JSON 数组编解码 | SPEC transport | `SyncSchedulerAndJSONCodecTests` / `SyncRemoteJSONCodec` |
| HTTP Auth 登录/恢复/登出/错误；InMemoryAuthSessionStore | Auth | `HTTPAuthAndSyncRemoteTests` |
| HTTPSyncRemote query/Prefer/token 守卫 | PostgREST | `HTTPAuthAndSyncRemoteTests` |
| FeedFetcher 过大/404/过多重定向 | Feed | `HTTPAuthAndSyncRemoteTests` |
| 收藏触发下载 / 听完删下载 / tombstone | F08/F11 便利 | `ApplicationServicesBehaviorTests` |
| SleepTimer 到期/取消；连续播放 | A23–A25 | `M3QueueSleepTests` |
| 倍速 / 跳过秒数 | A20 | `PlaybackControllerTests.playbackRateAndSkipUsePlaybackSettings` |
| 加载失败 → failed + retry；nil duration skip | 播放边界 | `PlaybackBoundaryTests` |
| SchemaV8 itunesID / contentUpdatedAt 重开 | F14 | `SchemaV8FieldPersistenceTests` |
| Feed 解析 / 订阅刷新 / GUID 升级 | A06–A14 | `RSSFeedParserTests` / `RefreshAndLifecycleTests` |
| invalidate → staleDiscarded；due interval | 刷新 | `FeedFetcherAndRefreshGapTests` |
| 下载去重 / 自动下载 / 清理保护当前播放 | A29/A34–A36 | `SearchDownloadCleanupTests` |
| 下载 pause/resume/cancel/retry | 下载控制 | `DownloadControlTests` |
| Cleanup episode / keepNewest / globalPlayed | 清理范围 | `DownloadControlTests` |
| OPML 部分失败 / skip existing / noFeeds | OPML | `OPMLPartialImportTests` / `OPMLAndDirectoryClientTests` |
| 播放续播 / 切集会话 | A17–A19 | `PlaybackControllerTests` / `EpisodeStateStoreTests` |

## 仍人工 / 后置

- A38–A42（系统媒体、窗口生命周期、本地化、VoiceOver）
- A44–A45（7 日试用、分发安装）
- Live 双端 sync 冒烟、Google OAuth
- 账号切换清空本地用户态库（产品能力未齐）
- Keychain 真机/沙盒读写（协议由 `InMemoryAuthSessionStore` 覆盖）
- ModelContext.save 深层 rollback（无 DI，难稳定注入）

## 交付门（本会话）

| 命令 | 关键结果 | 退出码 |
|------|----------|--------|
| `swift test --package-path apps/apple/Packages/LarkFMCore` | `Test run with 29 tests in 1 suite passed` | 0 |
| `swift test --package-path apps/apple/Packages/LarkFMInfrastructure` | `Test run with 99 tests in 12 suites passed` | 0 |
| `xcodebuild … LarkFM-macOS … build` | `** BUILD SUCCEEDED **` | 0 |
