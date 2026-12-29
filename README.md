[English](README.md) | [简体中文](README.zh-CN.md)

# LarkFM

LarkFM is a podcast client monorepo with independent implementations for each platform. The current focus is the Swift and SwiftUI macOS client in [`apps/apple`](apps/apple). Linux is provisionally using MyGo and Go, with the implementation in [`apps/linux-mygo`](apps/linux-mygo) at L6 (sign-in, pull/push, tombstones). Windows follows the C#/.NET and WinUI 3 plan and starts once the Apple client is stable. Android is planned in Kotlin and Jetpack Compose.

## Features

The macOS client implements subscriptions, playback, queue, downloads, library search, and local persistence. Account sync stays off at macOS launch. The Linux implementation includes the native-v1 sync flow. The list below describes the product scope. The Android directory is a scaffold, and the Windows project has yet to be created.

- **Subscriptions**: subscribe by RSS URL with episode preview and selection; subscribed feeds refresh on a configurable schedule.
- **Playback**: background playback and lock-screen controls, 0.5×–2.0× speed, configurable skip durations, continuous play, sleep timer, and a play queue.
- **Offline downloads**: download individual episodes, batches, or an entire podcast; pause, resume, and cancel downloads, with support for resuming partial downloads; configure automatic download policies and clean up cached files by type, podcast, or retention count.
- **Library**: local search, favorites, playback history, search history, and downloaded episodes.
- **Cloud sync**: after signing in with Supabase, subscriptions, playback history, favorites, and the play queue sync incrementally across devices.

## Tech stack

| Client | Technology |
|--------|----------------------|
| Apple (current, macOS first) | Swift 6, SwiftUI, Observation, SwiftData, AVFoundation, URLSession |
| Linux (provisional) | Go, MyGo, SQLite |
| Windows (later) | C#, .NET, WinUI 3, Windows App SDK, SQLite |
| Android (later) | Kotlin, Jetpack Compose, Coroutines/Flow, Room, Media3 |

Clients share versioned contracts and fixtures, with independent implementations and platform UI.

## Getting started

- **macOS**. Open `apps/apple/LarkFM.xcodeproj` in Xcode and run the `LarkFM-macOS` scheme. The iOS target is separate, and M5 iOS adaptation is deferred. See the [Apple README](apps/apple/README.md).
- **Linux**. Use the MyGo development commands in the [Linux README](apps/linux-mygo/README.md).

## Project structure

```text
apps/
├── apple/            # Native iOS/macOS; macOS is the current client
├── android/          # Native Android client (directory scaffold, no Gradle project)
└── linux-mygo/       # Provisional Linux implementation, MyGo + Go, currently L6
packages/
├── contracts/        # native-v1 feed, behavior, and sync fixtures; api/ and parity/ are empty
├── design/           # Brand semantics and assets; generators added when needed
└── i18n/             # Shared string keys and translations (phase 2)
supabase/             # native-v1 sync schema and row-level security
docs/                 # Native client verification records
scripts/              # Includes the Apple synthetic-library baseline script
```

## Documentation

- [apps/apple/README.md](apps/apple/README.md) / [apps/linux-mygo/README.md](apps/linux-mygo/README.md) / [apps/android/README.md](apps/android/README.md): native clients and their current stage
- [docs/README.md](docs/README.md): documentation index organized by task
- [Shared fixtures](packages/contracts/README.md)

## Pre-delivery checks

Run `python3 scripts/check.py` from the repository root. It checks changes against HEAD, including untracked files.
Use `--base <ref>` for committed changes, `--all` for all local gates, `--ios` to add the simulator build, or `--lint-only` for repository lint.

The checks also validate non-merge commits ahead of the configured upstream. To validate a draft, run `python3 scripts/check.py --commit-msg <file>`.

## License

LarkFM is licensed under the [Mozilla Public License 2.0 (MPL-2.0)](LICENSE).

The cloud sync backend under `supabase/` is licensed under [AGPL-3.0](supabase/LICENSE).

### Trademarks

The `LarkFM` / `Lark FM` name, logo, app icons, and related brand assets are not covered by the open-source license. All rights are reserved by the author. If you redistribute modified or unmodified builds, you must use a different name and icon.
