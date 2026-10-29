[English](README.md) | [简体中文](README.zh-CN.md)

# LarkFM

A native podcast client monorepo. Development starts fresh on Apple with Swift and SwiftUI; Windows will use C# + WinUI 3 and Android will use Kotlin + Jetpack Compose. The existing Flutter code in [`apps/desktop`](apps/desktop) is a reference for features and business logic. New clients do not require its data, API, or implementation compatibility. The native clients are currently scaffolds: [`apps/apple`](apps/apple) has a placeholder Xcode project, [`apps/android`](apps/android) has directories, and the Windows project has not been created. See the [native platform architecture](docs/superpowers/specs/2026-10-29-native-platform-architecture.md).

## Features

The following capabilities describe the Flutter reference implementation and inform the native product scope; they are not yet implemented in the native clients.

- **Subscriptions**: subscribe by RSS URL with episode preview and selection; subscribed feeds refresh on a configurable schedule.
- **Playback**: background playback and lock-screen controls, 0.5×–2.0× speed, configurable skip durations, continuous play, sleep timer, and a play queue.
- **Offline downloads**: download individual episodes, batches, or an entire podcast; pause, resume, and cancel downloads, with support for resuming partial downloads; configure automatic download policies and clean up cached files by type, podcast, or retention count.
- **Library**: local search, favorites, playback history, search history, and downloaded episodes.
- **Cloud sync**: after signing in with Supabase, subscriptions, playback history, favorites, and the play queue sync incrementally across devices.
- **Theming**: a custom HOCON-driven design system that follows the system light/dark mode and does not use Material `ThemeData`.

## Tech stack

| Client | Planned native stack |
|--------|----------------------|
| Apple (first) | Swift 6, SwiftUI, Observation, SwiftData, AVFoundation, URLSession |
| Windows (later) | C#, .NET, WinUI 3, Windows App SDK, SQLite |
| Android (later) | Kotlin, Jetpack Compose, Coroutines/Flow, Room, Media3 |

Clients share versioned contracts and fixtures, with independent implementations and platform UI. The Flutter reference uses Riverpod 3, Isar, `just_audio`, `audio_service`, Dio, Supabase, the custom `AppRouter`, and HOCON themes; these choices do not constrain the new clients.

## Getting started

These commands run the existing Flutter reference. For planned native development, start with the [Apple README](apps/apple/README.md) and architecture document above.

Requirements: Flutter with Dart SDK `^3.9.2` (desktop client).

From the repository root:

```bash
# For sign-in / cloud sync: copy the template and fill in your Supabase credentials
cp .env.example .env

(cd apps/desktop && flutter pub get)
./run.sh
```

`./run.sh` is a root wrapper that delegates to `apps/desktop/run.sh`. It reads `.env` from the repository root and passes the values as `--dart-define` arguments. It launches on the current desktop platform by default; pass a platform argument to target iOS or Android:

```bash
./run.sh ios
./run.sh android
```

For iOS and Android, the target device comes from `iOS_Device_ID` and `Android_Device_ID` in `.env`. Run `flutter devices` to list available devices.

`./run.sh` requires a `.env` file and exits when it is missing. Running `flutter run` directly from `apps/desktop` does not read `.env`. To run without Supabase credentials, copy `.env.example` as-is (the placeholder values make the app skip cloud initialization) or use `flutter run` from `apps/desktop`; local subscriptions, playback, and downloads remain available. See [docs/guides/supabase_setup.md](docs/guides/supabase_setup.md) for details.

The native clients contain no business code yet. Open `apps/apple/LarkFM.xcodeproj` in Xcode to inspect the iOS/macOS skeleton; `apps/android` has directories but no Gradle project. Each client README lists its planned stack.

## Project structure

```text
apps/
├── desktop/          # Legacy Flutter reference implementation
├── apple/            # Native iOS/macOS client (Xcode scaffold)
└── android/          # Native Android client (directory scaffold)
packages/
├── contracts/        # Schema, sync protocol, golden cases, feed fixtures, and parity matrix (placeholders)
├── design/           # Brand semantics and assets; generators added when needed
└── i18n/             # Shared string keys and translations (phase 2)
supabase/             # Supabase workspace (migrations directory; config and seed pending)
docs/                 # Database, sync, downloads, theming, and other guides
scripts/              # Repository automation (placeholder)

apps/desktop/lib/
├── core/             # Routing, theming, auth, sync, refresh scheduling, and logging
├── data/             # Isar database, data sources, models, repositories, download and RSS services
├── domain/           # Entities, repository interfaces, and use cases
├── presentation/     # Pages, shared widgets, and Riverpod providers
├── src/              # Conditional window utility implementations (native and unsupported)
├── main.dart         # App entry point and multi-window bootstrap
├── multi_window.dart
└── window_utils.dart
apps/desktop/assets/themes/  # colors.conf / typography.conf / styles.conf
apps/desktop/test/           # Unit, widget, and data source tests
apps/desktop/integration/    # Remote sync integration test
```

After changing an Isar collection definition, regenerate the model code from the desktop project:

```bash
(cd apps/desktop && dart run build_runner build --delete-conflicting-outputs)
```

## Documentation

- [AGENTS.md](AGENTS.md): coding conventions, architecture rules, and the full documentation index; the root entry point for developers and AI agents
- [apps/desktop/README.md](apps/desktop/README.md): desktop client commands and local development notes
- [apps/apple/README.md](apps/apple/README.md) / [apps/android/README.md](apps/android/README.md): native client scaffolds and planned stack
- [docs/README.md](docs/README.md): documentation index organized by task
- [docs/reference/database.md](docs/reference/database.md): Isar collection definitions, relationships, and code generation
- [docs/guides/supabase_setup.md](docs/guides/supabase_setup.md): Supabase credential setup and initialization troubleshooting
- [docs/debugging/sync_debug_guide.md](docs/debugging/sync_debug_guide.md): cloud sync triggers, logs, and troubleshooting
- [docs/guides/audio_download_usage.md](docs/guides/audio_download_usage.md): download and cache cleanup APIs
- [docs/theme/overview.md](docs/theme/overview.md): HOCON theme loading and usage
- [docs/reference/platform_permissions.md](docs/reference/platform_permissions.md): platform permissions, sandboxing, and file access
- [docs/superpowers/specs/2026-10-29-native-platform-architecture.md](docs/superpowers/specs/2026-10-29-native-platform-architecture.md): current native architecture, Apple implementation stages, and Windows/Android direction
- MVP planning (Chinese): [scope and product rules](docs/superpowers/specs/2026-10-29_mvp_scope.md), [delivery plan](docs/superpowers/plans/2026-10-29_mvp_delivery_plan.md), and [acceptance checklist](docs/superpowers/specs/2026-10-29_mvp_acceptance.md). These describe planned work, not implemented capabilities.
- [docs/superpowers/specs/2026-10-27-rename-plan.md](docs/superpowers/specs/2026-10-27-rename-plan.md): project rename record and the storage identifiers intentionally left unchanged

## Pre-delivery checks

Before delivering code, **you must** run the following commands from the repository root and confirm they pass:

```bash
cd apps/desktop
flutter analyze   # static analysis; zero warnings required
flutter test      # full test suite
```

Pass criteria:

- `flutter analyze`: final line `No issues found!`, exit code `0`; any reported issue means failure
- `flutter test`: final line `All tests passed!`, exit code `0`; `Some tests failed.` means failure

For the AI-agent end-of-session delivery gate (run the commands and record the results in the delivery summary), see [AGENTS.md](AGENTS.md#交付前检查).

### CI policy

The project currently has **no hosted CI** (no GitHub Actions or GitLab CI pipeline). Delivery verification relies on developers running the two commands above locally.

This is intentional: the project is in early iteration, and the test suite and multi-platform build matrix are not yet fully stable, so a mandatory CI gate would add excessive maintenance cost. If CI is added later, the minimal pipeline should use `flutter analyze` and `flutter test` as its pass criteria.
