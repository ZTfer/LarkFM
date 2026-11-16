# M4 / A45 安装、签名与公证说明

本文件提供可执行步骤；**公证与商店上传需人工证书与 Apple 账号**，本会话不宣称已完成。

## 本地可安装构建（macOS）

```bash
cd apps/apple
xcodebuild -project LarkFM.xcodeproj -scheme LarkFM-macOS \
  -configuration Release -destination 'platform=macOS' \
  -derivedDataPath /tmp/LarkFM-dd build
```

产物通常位于：

`/tmp/LarkFM-dd/Build/Products/Release/LarkFM-macOS.app`

## 签名（需开发者证书）

```bash
codesign --force --deep --options runtime \
  --sign "Developer ID Application: <YOUR NAME> (<TEAM_ID>)" \
  /tmp/LarkFM-dd/Build/Products/Release/LarkFM-macOS.app
codesign --verify --verbose=2 /tmp/LarkFM-dd/Build/Products/Release/LarkFM-macOS.app
```

## 公证（需 App Store Connect API 或 Apple ID）

```bash
# 打 zip 后提交公证；具体凭证用 notarytool store-credentials 预先配置
ditto -c -k --keepParent LarkFM-macOS.app LarkFM-macOS.zip
xcrun notarytool submit LarkFM-macOS.zip --keychain-profile "<PROFILE>" --wait
xcrun stapler staple LarkFM-macOS.app
```

## 安装验收清单

- [ ] 干净用户账户拖入 `/Applications` 可启动
- [ ] 闸门提示可正常打开（公证后）
- [ ] 沙盒下可订阅 RSS、播放、下载落盘
- [ ] 诊断导出不含凭据 / 敏感 query

## 已知问题栏

| 问题 | 影响 | 规避 |
|------|------|------|
| （填写） | | |
