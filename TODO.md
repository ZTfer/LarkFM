# 开源前待办

记录于 2026-12-06（Asia/Shanghai）。本地仓库在 `LarkFM_App`，远程是 `ZTfer/LarkFM`。当时 `develop` 与 `origin/develop` 均为 `d8d52004`，工作区干净。先不改成公开仓库。

## 必须先处理

1. 补上 `LICENSE`（README 里也还没有许可证说明）。
2. 去掉 `docs/reference/uuid_filename_guide.md` 里的个人路径 `/Users/ztfer/...`。
3. 确认产品名 LarkFM 和 bundle ID `studio.mellowbit.larkfm`：和飞书 Lark、以及 App Store 上的 Lark Player 可能撞名，需要自己决定能不能接受。

## 建议一并处理

- 从公开内容里拿掉已跟踪的 IDE / agent 目录：`.agents/`、`.trae/`、`.qoder/`（含较大的 repowiki 记录），以及 `.archify` 下体积较大的 html。
- 在 README 里说明 Flutter 里保留的 TinyCast 旧存储标识是有意冻结的，详见 `docs/superpowers/specs/2026-10-27-rename-plan.md`。
- 按需补充 `CONTRIBUTING`、issue 模板或 CI（当前是有意不接托管 CI）。

## 已经可以保留

- 中英 README 和 macOS / Linux 构建说明比较完整。
- `.env` 已被忽略，仓库里没有发现已提交的密钥；本地 `.env` 不要提交。
- 没有跟踪 ipa / apk / dmg / keystore / 描述文件。
- Android 目前是脚手架，Flutter 客户端已暂停开发，README 里已经写清即可。
