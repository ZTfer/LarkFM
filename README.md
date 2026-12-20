[English](README.md) | [简体中文](README.zh-CN.md)

# LarkFM

LarkFM is a podcast client monorepo with independent implementations for each platform. The current focus is the Swift and SwiftUI macOS client in [`apps/apple`](apps/apple). Linux is provisionally using MyGo and Go, with the implementation in [`apps/linux-mygo`](apps/linux-mygo) at L6 (sign-in, pull/push, tombstones). Windows follows the C#/.NET and WinUI 3 plan and starts once the Apple client is stable. Android is planned in Kotlin and Jetpack Compose. Development on the existing Flutter client in [`apps/desktop`](apps/desktop) is paused. Its code remains available as a reference for features and business logic.

## Features

The macOS client implements subscriptions, playback, queue, downloads, library search, and local persistence. Account sync stays off at macOS launch. The Linux implementation includes the native-v1 sync flow. The list below describes the product scope. The paused Flutter client also has a HOCON theme. The Android directory is a scaffold, and the Windows project has yet to be created.

- **Subscriptions**: subscribe by RSS URL with episode preview and selection; subscribed feeds refresh on a configurable schedule.
- **Playback**: background playback and lock-screen controls, 0.5×–2.0× speed, configurable skip durations, continuous play, sleep timer, and a play queue.
- **Offline downloads**: download individual episodes, batches, or an entire podcast; pause, resume, and cancel downloads, with support for resuming partial downloads; configure automatic download policies and clean up cached files by type, podcast, or retention count.
- **Library**: local search, favorites, playback history, search history, and downloaded episodes.
- **Cloud sync**: after signing in with Supabase, subscriptions, playback history, favorites, and the play queue sync incrementally across devices.

## Tech stack

| Client | Technology |
|--------|----------------------|
| Apple (current, macOS first) | Swift 6, SwiftUI, Observation, SwiftData, AVFoundation, URLSession |
| Linux (provisional) | Go, MyGo, SQLite. Flutter remains an alternative. |
| Windows (later) | C#, .NET, WinUI 3, Windows App SDK, SQLite |
| Android (later) | Kotlin, Jetpack Compose, Coroutines/Flow, Room, Media3 |

Clients share versioned contracts and fixtures, with independent implementations and platform UI. The Flutter reference uses Riverpod 3, Isar, `just_audio`, `audio_service`, Dio, Supabase, the custom `AppRouter`, and HOCON themes; these choices do not constrain the new clients.

## Getting started

- **macOS**. Open `apps/apple/LarkFM.xcodeproj` in Xcode and run the `LarkFM-macOS` scheme. The iOS target is separate, and M5 iOS adaptation is deferred. See the [Apple README](apps/apple/README.md).
- **Linux**. Use the MyGo development commands in the [Linux README](apps/linux-mygo/README.md).

### Running the paused Flutter client for reference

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

## Project structure

```text
apps/
├── desktop/          # Paused Flutter client, kept for reference
├── apple/            # Native iOS/macOS; macOS is the current client
├── android/          # Native Android client (directory scaffold, no Gradle project)
└── linux-mygo/       # Provisional Linux implementation, MyGo + Go, currently L6
packages/
├── contracts/        # native-v1 feed, behavior, and sync fixtures; api/ and parity/ are empty
├── design/           # Brand semantics and assets; generators added when needed
└── i18n/             # Shared string keys and translations (phase 2)
supabase/             # native-v1 sync schema and row-level security
docs/                 # Database, sync, downloads, theming, and other guides
scripts/              # Includes the Apple synthetic-library baseline script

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

The Flutter client keeps its TinyCast storage identifiers so it can read existing libraries and settings.

## Documentation

- [apps/desktop/README.md](apps/desktop/README.md): commands for running the paused Flutter client
- [apps/apple/README.md](apps/apple/README.md) / [apps/linux-mygo/README.md](apps/linux-mygo/README.md) / [apps/android/README.md](apps/android/README.md): native clients and their current stage
- [docs/README.md](docs/README.md): documentation index organized by task
- [docs/reference/database.md](docs/reference/database.md): Isar collection definitions, relationships, and code generation
- [docs/guides/supabase_setup.md](docs/guides/supabase_setup.md): Supabase credential setup and initialization troubleshooting
- [docs/debugging/sync_debug_guide.md](docs/debugging/sync_debug_guide.md): cloud sync triggers, logs, and troubleshooting
- [docs/guides/audio_download_usage.md](docs/guides/audio_download_usage.md): download and cache cleanup APIs
- [docs/theme/overview.md](docs/theme/overview.md): HOCON theme loading and usage
- [docs/reference/platform_permissions.md](docs/reference/platform_permissions.md): platform permissions, sandboxing, and file access
- [Shared fixtures](packages/contracts/README.md)

## Pre-delivery checks

Run `python3 scripts/check.py` from the repository root. It checks changes against HEAD, including untracked files.
Use `--base <ref>` for committed changes, `--all` for all local gates, `--ios` to add the simulator build, or `--lint-only` for repository lint.
