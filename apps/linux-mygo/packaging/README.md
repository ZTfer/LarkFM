# Linux packaging (L5)

## Runtime dependencies

- **GTK 3** for native MyGo windows
- WebKitGTK only if a webview window is added later (not used today)

## Build

From `apps/linux-mygo`:

```bash
go tool mygo build
```

On **Linux**, MyGo emits (under `build/`) by default:

- `larkfm-<version>-linux-<arch>.tar.gz` with `install.sh`
- Debian `.deb` (when `linux.formats` includes `deb`)
- RPM (when `linux.formats` includes `rpm`)
- `.desktop` entry + icon via MyGo packaging helpers

`mygo.json` already sets:

- `identifier`: `studio.mellowbit.larkfm`
- `version`: `0.1.0`
- `linux.maintainer`

## Cross-platform note

`go tool mygo build` on macOS produces a **macOS** app for local smoke tests. Real **deb/rpm** and GTK window verification require a Linux builder or CI agent. That gap is recorded in the L5 acceptance note and does not block the `go test` / `mygo vet` delivery gate on the development machine.

## Flatpak / Snap

Out of scope for L5 (optional later). Prefer deb/rpm first.
