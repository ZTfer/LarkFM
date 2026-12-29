# 开源前待办

完成下列确认前，仓库保持私有。

## 必须先处理

1. 确定开源许可证，补上 `LICENSE`，并在中英 README 中说明。
2. 确认产品名 LarkFM 和 bundle ID `studio.mellowbit.larkfm`：和飞书 Lark、以及 App Store 上的 Lark Player 可能撞名，需要自己决定能不能接受。

## 建议一并处理

- 检查是否需要公开 `.qoder/settings.json` 和 `.archify/` 下的交互式架构图及源数据。
- macOS AppIcon 暂时留空，发布前由维护者补上正式图标。
- 按需补充 `CONTRIBUTING`、issue 模板或 CI（当前是有意不接托管 CI）。

## 已经可以保留

- 中英 README 和 macOS / Linux 构建说明比较完整。
- `.env` 已被忽略，仓库里没有发现已提交的密钥；本地 `.env` 不要提交。
- 没有跟踪 ipa / apk / dmg / keystore / 描述文件。
- Android 目前是脚手架，README 里已经写清即可。
