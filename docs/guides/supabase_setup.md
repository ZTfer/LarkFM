# Supabase 云服务配置指南

## 新建同步数据库

新项目按顺序应用 [native-v1 基础迁移](../../supabase/migrations/20261201093000_native_sync_schema.sql) 和 [账号目录与快照迁移](../../supabase/migrations/20261201142500_account_scoped_native_sync.sql)。订阅、目录、收听历史、收藏和队列都按账号隔离。原生客户端用账号内的播客键推送目录，通过 `native_sync_snapshot` 一次读取账号资料。

已有 native-v1 库在备份后应用第二份迁移，再让 Apple 与 Linux 客户端使用新协议。迁移按已有订阅、收藏、队列和历史重连目录关联。旧共享目录中的地址缺少可靠的账号归属，迁移只复制最低限度的元数据。升级后先从保有原始订阅资料的设备同步一次，再同步新设备。客户端首次使用快照时会重连已知成员和待同步删除。依赖旧全局目录冲突键的客户端需与这次数据库变更协调升级。服务端凭据只用于受信任的管理流程。 [Supabase RLS 文档](https://supabase.com/docs/guides/database/postgres/row-level-security)

## 原生客户端

- **macOS** 默认关闭账号入口和同步。启用账号功能的开发构建先读运行进程的 `SUPABASE_URL`、`SUPABASE_ANON_KEY`，再读应用配置。账号库按项目和用户隔离。Google 登录另需配置应用回调 URI。 [Apple 验证说明](../../apps/apple/README.md#macos-账号与跨端验证)
- **Linux MyGo** 从运行进程读取 `SUPABASE_URL` 和 `SUPABASE_ANON_KEY`。设置页提供登录和立即同步。Linux 会话存储需要桌面 Secret Service 和 `secret-tool`。 [Linux 配置说明](../../apps/linux-mygo/README.md)
