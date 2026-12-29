# 原生客户端权限

macOS 在 [LarkFM.entitlements](../../apps/apple/Apps/macOS/LarkFM.entitlements) 中启用 App Sandbox、出站网络连接和用户选择文件的读写权限。应用管理的[下载文件](uuid_filename_guide.md)保存在自身的 Application Support 目录中。

Linux 的账号会话依赖桌面 Secret Service 和 `secret-tool`，配置步骤见 [Linux 客户端](../../apps/linux-mygo/README.md)。
