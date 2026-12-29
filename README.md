[English](README.md) | [简体中文](README.zh-CN.md)

# LarkFM

LarkFM is a podcast client monorepo with independent implementations for each platform. The current focus is the Swift and SwiftUI macOS client in [`apps/apple`](apps/apple). Linux is provisionally using MyGo and Go, with the implementation in [`apps/linux-mygo`](apps/linux-mygo) at L6 (sign-in, pull/push, tombstones). Windows follows the C#/.NET and WinUI 3 plan and starts once the Apple client is stable. Android is planned in Kotlin and Jetpack Compose. Development on the existing Flutter client in [`apps/desktop`](apps/desktop) is paused. Its code remains available as a reference for features and business logic. See the [native platform architecture](docs/superpowers/specs/2026-10-29-native-platform-architecture.md).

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
├── contracts/        # native-v1 feed, behavior, and sync text; api/ and parity/ are empty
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

## Documentation

- [AGENTS.md](AGENTS.md): coding conventions, architecture rules, and the full documentation index; the root entry point for developers and AI agents
- [apps/desktop/README.md](apps/desktop/README.md): commands for running the paused Flutter client
- [apps/apple/README.md](apps/apple/README.md) / [apps/linux-mygo/README.md](apps/linux-mygo/README.md) / [apps/android/README.md](apps/android/README.md): native clients and their current stage
- [docs/README.md](docs/README.md): documentation index organized by task
- [docs/reference/database.md](docs/reference/database.md): Isar collection definitions, relationships, and code generation
- [docs/guides/supabase_setup.md](docs/guides/supabase_setup.md): Supabase credential setup and initialization troubleshooting
- [docs/debugging/sync_debug_guide.md](docs/debugging/sync_debug_guide.md): cloud sync triggers, logs, and troubleshooting
- [docs/guides/audio_download_usage.md](docs/guides/audio_download_usage.md): download and cache cleanup APIs
- [docs/theme/overview.md](docs/theme/overview.md): HOCON theme loading and usage
- [docs/reference/platform_permissions.md](docs/reference/platform_permissions.md): platform permissions, sandboxing, and file access
- [docs/superpowers/specs/2026-10-29-native-platform-architecture.md](docs/superpowers/specs/2026-10-29-native-platform-architecture.md): platform technology choices, shared contracts, and delivery stages
- MVP planning (Chinese): [scope and product rules](docs/superpowers/specs/2026-10-29_mvp_scope.md), [delivery plan](docs/superpowers/plans/2026-10-29_mvp_delivery_plan.md), and [acceptance checklist](docs/superpowers/specs/2026-10-29_mvp_acceptance.md). Scope rules still apply. Checked acceptance cases are recorded in the checklist, not implied by the presence of code.
- [docs/superpowers/specs/2026-10-27-rename-plan.md](docs/superpowers/specs/2026-10-27-rename-plan.md): project rename record and the storage identifiers intentionally left unchanged

## Pre-delivery checks

Run the gate for each tree you changed. A session that touches more than one tree runs each matching gate.

Apple (`apps/apple/`), current focus macOS:

```bash
swift test --package-path apps/apple/Packages/LarkFMCore
swift test --package-path apps/apple/Packages/LarkFMInfrastructure
xcodebuild -project apps/apple/LarkFM.xcodeproj -scheme LarkFM-macOS -destination 'platform=macOS' build
```

Flutter reference (`apps/desktop/`):

```bash
cd apps/desktop
flutter analyze   # final line: No issues found!
flutter test      # final line: All tests passed!
```

Linux MyGo (`apps/linux-mygo/`):

```bash
cd apps/linux-mygo
CGO_ENABLED=0 go test ./...
go tool mygo vet .
```

Pass criteria: `swift test` and `go test` exit `0`; `xcodebuild` ends with `** BUILD SUCCEEDED **`; Flutter matches the final lines above. Skipped Flutter tests do not fail the gate, but a new skip needs a reason.

The agent delivery summary records the command, the key result line, and the exit code. See [AGENTS.md](AGENTS.md#交付前检查).

### CI policy

The project currently has **no hosted CI** (no GitHub Actions or GitLab CI pipeline). Delivery verification is the local gate for the paths that changed.

This is intentional: the project is in early iteration, and the test suite and multi-platform build matrix are not yet fully stable, so a mandatory CI gate would add excessive maintenance cost. If CI is added later, the minimal pipeline should call the Flutter, Apple, and Linux commands by path.

## License

LarkFM is licensed under the [Mozilla Public License 2.0 (MPL-2.0)](LICENSE).

The cloud sync backend under `supabase/` is licensed under [AGPL-3.0](supabase/LICENSE).

### Trademarks

The `LarkFM` / `Lark FM` name, logo, app icons, and related brand assets are not covered by the open-source license. All rights are reserved by the author. If you redistribute modified or unmodified builds, you must use a different name and icon.
