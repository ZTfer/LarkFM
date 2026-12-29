# 下载文件命名与存储

Apple 和 Linux 将 feedKey 和 episodeKey 用竖线连接，取 UTF-8 字节的 SHA-256 十六进制摘要，追加 `.audio`。未完成的下载再追加 `.partial`。同一组键始终对应相同的相对路径。

macOS 的 [DownloadFileStore](../../apps/apple/Packages/LarkFMInfrastructure/Sources/LarkFMInfrastructure/Downloads/DownloadFileStore.swift) 将相对路径解析到应用的 Application Support 目录下的 `LarkFM/audio/`。排查缺失文件时，核对资料库中的相对路径和该目录中的文件。

两端实现见 [Swift](../../apps/apple/Packages/LarkFMCore/Sources/LarkFMCore/Downloads/DownloadFileNaming.swift) 和 [Go](../../apps/linux-mygo/internal/downloads/naming.go)。
