# 原生客户端数据库

macOS 通过 SwiftData 管理本地资料。查看 [模型定义](../../apps/apple/Packages/LarkFMInfrastructure/Sources/LarkFMInfrastructure/Persistence/Models.swift) 和 [存储初始化与迁移](../../apps/apple/Packages/LarkFMInfrastructure/Sources/LarkFMInfrastructure/Persistence/PersistenceStore.swift)。下载记录只保存相对路径，文件位置见[下载文件命名](uuid_filename_guide.md)。

Linux 使用 SQLite，配置见 [Linux 客户端](../../apps/linux-mygo/README.md)。两个客户端通过 [Supabase](../guides/supabase_setup.md) 同步账号数据，各自维护本地数据库。
