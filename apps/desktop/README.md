# LarkFM Desktop（Flutter）

现有 Flutter 客户端，迁移自仓库根目录，仅作功能与业务逻辑参考。Linux 桌面试验线在 `apps/linux-mygo`。本目录仍保留 Android / iOS / macOS 构建目标，供对照旧行为。

## 工具链

- Flutter，Dart SDK `^3.9.2`
- Riverpod 3、Isar Community、just_audio / audio_service、Dio、Supabase

## 常用命令

```bash
flutter pub get
flutter analyze
flutter test
```

本地调试通过根目录转发脚本执行，`.env` 仍放在仓库根目录：

```bash
cd ../..
./run.sh          # 当前桌面平台
./run.sh ios      # 过渡目标
./run.sh android  # 过渡目标
```

修改 Isar Collection 后重新生成代码：

```bash
dart run build_runner build --delete-conflicting-outputs
```

## 文档

- [仓库根 README](../../README.md)
- [数据库](../../docs/reference/database.md)
- [云同步调试](../../docs/debugging/sync_debug_guide.md)
- [主题系统](../../docs/theme/overview.md)
- [平台权限](../../docs/reference/platform_permissions.md)
- [Monorepo 设计](../../docs/superpowers/specs/2026-10-22-native-monorepo-design.md)
