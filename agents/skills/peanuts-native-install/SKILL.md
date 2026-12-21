---
name: peanuts-native-install
description: Build and push Switch ROMs/updates/DLC (including multi-part RAR5 archives) to an Android device running Peanuts Native, preferring fast host-computer builds on macOS/Linux/Windows and falling back to on-device ADB builds via dev.peanuts.ctl.Command.
---

# Peanuts Native install

Extract, build, and push Switch games to an ADB-connected device running Peanuts Native (`dev.nxnative.android.peanuts`).

Scripts prefer **host build** (much faster on a PC/Mac via `igawa6/peanuts-native`) and fall back to **on-device build** (`adb push` + `dev.peanuts.ctl.Command` `scan`/`build`) if the host builder or `prod.keys` is missing or fails.

Before proceeding, check required tools and inputs (`adb`, `unar`/`7z`, `prod.keys`, host builder repo/`dotnet`). Also confirm both the on-device Peanuts Native app (`dev.nxnative.android.peanuts`) and the host builder repo (`igawa6/peanuts-native`) are up to date before building (for example, `git fetch`/check updates for the repo and check the installed app version against the latest release). If anything is missing or outdated (for example, `prod.keys` missing a required `key_area_key_application_XX`), inform the user and recommend or ask to install/update it before falling back or continuing.

## Usage
- macOS / Linux / Git Bash:
  ```sh
  bash scripts/peanuts-install.sh <folder-or-files...>
  ```
- Windows (PowerShell):
  ```powershell
  .\scripts\peanuts-install.ps1 <folder-or-files...>
  ```
- Windows GUI alternative: [Peanuts Native Builder](https://github.com/davdxpx/peanuts-native-builder/releases/latest) (drag and drop game files; handles USB/Wi-Fi ADB directly).

Environment overrides:
- `HOST_BUILD`: `1` (default, prefer host build) or `0` (force on-device build).
- `FALLBACK`: `1` (default, fall back to on-device build if host build fails) or `0`.
- `PEANUTS_REPO`: path to `igawa6/peanuts-native` clone (auto-checks `~/Documents/github/peanuts-native`, `~/github/peanuts-native`, `~/peanuts-native`).
- `NX_KEYS`: path to `prod.keys` (default: `~/.switch/prod.keys`). If missing locally, scripts attempt to pull `prod.keys` from known device paths (`PeanutsSetup/prod.keys`, Eden's `keys/prod.keys`, `/sdcard/switch/prod.keys`) before falling back to on-device build.
- `PEANUTS_DOTNET_SDK`: path to .NET 10 SDK `dotnet` binary (auto-checks `~/.dotnet/dotnet`).
- `ADB`: path to `adb` (auto-detects on `PATH`, macOS SDK, or Windows `%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe`).
- `DEVICE`: ADB serial when multiple devices are attached.
- `REMOTE_DIR`: target folder (default: auto-detects `/storage/<sd-id>/Roms/Switch`, falls back to `/sdcard/Roms/Switch`).
- `PKG`: package name (default: `dev.nxnative.android.peanuts`).
- `BUILD`: set `0` to skip starting on-device build after fallback push/scan (default: `1`).
- `CLEANUP`: `1` (default) waits for on-device builds to finish (`ready`) and deletes the pushed original dump files from `REMOTE_DIR` to avoid double storage usage; set `0` to keep them (needed only to apply a newer update later).
- `DRY_RUN`: set `1` to pass `--dry-run` to host builder (skipping push/build).

## Host builder setup (one-time)
- **macOS:** Clone `igawa6/peanuts-native`, install `cmake` + Xcode CLT + .NET SDK `10.0.114` (e.g. to `~/.dotnet`), run `scripts/bananative.command setup`, place `prod.keys` at `~/.switch/prod.keys`.
- **Linux:** Clone `igawa6/peanuts-native`, install `cmake`, `gcc`, `zlib`, Python 3.14 env (`android/environment.yml`), .NET SDK `10.0.114`.
- **Windows:** Clone `igawa6/peanuts-native`, install `cmake`, MSYS2 UCRT64 (`mingw-w64-ucrt-x86_64-gcc`, `mingw-w64-ucrt-x86_64-zlib`), .NET SDK `10.0.114`, run `scripts\bananative.bat setup`, place `prod.keys` at `%USERPROFILE%\.switch\prod.keys`. Or just use the Peanuts Native Builder GUI.

## Key facts
- Peanuts Native exposes `dev.peanuts.ctl.Command` on release builds with no UI toggle needed (guarded by `android.permission.DUMP`, which `adb shell` holds).
- Always use `unar` (or `7z` on Windows) for `.rar` archives; `bsdtar` silently truncates multi-part RAR5 files.
- Never put a trailing space in the remote folder path (e.g. `.../Roms/Switch `); Peanuts Native trims paths and misses the folder.
- Upstream `MainActivity --es add_game` refuses encrypted retail NSPs; for on-device fallback always use `dev.peanuts.ctl.Command` (`scan` then `build`).
- Monitor on-device builds in `/sdcard/Android/data/<PKG>/files/ctl/status.json` or `/sdcard/Android/data/<PKG>/files/build-logs/<TITLE_ID>.log`.
- If running `peanuts-build.command` / `push-pack.py` directly, ensure `adb`'s folder (e.g. `~/Library/Android/sdk/platform-tools`) is on `PATH`; the wrapper scripts prepend it automatically.
- Newer games fail `nximport_cli probe` with `prod.keys has no key_area_key_application_XX` when `prod.keys` is outdated; update `prod.keys` locally and on the device (`PeanutsSetup/prod.keys`, Eden's `keys/prod.keys`).
