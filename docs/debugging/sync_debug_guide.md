# 云同步调试手册（最小排查）

## 原生客户端排查

- macOS 默认以本地库启动。启用账号功能的开发构建登录后会立即同步，再每五分钟同步一次。使用菜单里的 **Export Diagnostics** 查看状态及失败步骤，或在 Console 过滤子系统 `studio.mellowbit.larkfm` 和类别 `sync`。
- Linux MyGo 从命令行启动可查看 `[SYNC]` 日志。设置页显示登录状态和上次同步时间，可用 **立即同步** 触发一次。登录报会话存储错误时，确认 `secret-tool` 和桌面 Secret Service 可用。
- `pull_*` 请求失败会跳过推送。`merge_*` 失败只影响对应合并步骤，其余拉取和推送继续，游标保留用于重试。`push_*` 或游标保存失败也会保留原游标。
- macOS 退出账号后回到本地库，原账号库、游标和待同步删除记录保留。跨设备验证用同一后端上的两个登录会话，删除验证同时检查 RLS 与两端同步结果。 [同步用例](../../packages/contracts/sync/native-v1/cases/)
