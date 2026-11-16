# macOS Flutter 能力补齐 — 验证记录

- 阶段：Phase1（详情/封面/分页/i18n/a11y）→ Phase2（OPML）→ Phase3（iTunes 目录搜索）
- 日期：2026-11-16
- 工作区：`apps/apple`
- 明确不做：主题、云同步、M5 iOS 适配专项

## 已完成

### Phase 1
- 播客头：`PodcastArtworkView` + 作者/摘要（`PlainTextHTML`）
- 剧集详情 sheet：播放 / 入队 / 下载 / 收藏
- `LibraryModel` 分页（`pageSize=50`，Load More + 滚到底）
- `Localizable.xcstrings` en/zh-Hans 扩展；主要控件 `accessibilityLabel`

### Phase 2
- Core：`OPMLCodec` 解析/序列化
- Infra：`OPMLImportService` 预览计划 → 确认导入（并发上限 2）+ 导出活跃订阅
- UI：Add Feed / Settings 导入；Settings `fileExporter` 导出

### Phase 3
- Core：`DirectorySearchHit`
- Infra：`ITunesPodcastSearchClient`（fixture 可测解析）
- UI：Add Feed → Directory Search；无 `feedUrl` 不可订阅；本地 Search 仍只搜资料库

## 自动检查

| 命令 | 关键结果 | 退出码 |
|------|----------|--------|
| `swift test --package-path apps/apple/Packages/LarkFMCore` | `Test run with 22 tests … passed` | 0 |
| `swift test --package-path apps/apple/Packages/LarkFMInfrastructure` | `Test run with 44 tests … passed` | 0 |
| `xcodebuild … LarkFM-macOS … build` | `** BUILD SUCCEEDED **` | 0 |
| `xcodebuild … LarkFM-iOS … build` | `** BUILD SUCCEEDED **` | 0 |

未改 `apps/desktop/`，未跑 Flutter 门。
