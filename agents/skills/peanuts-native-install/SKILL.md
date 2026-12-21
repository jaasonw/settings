---
name: peanuts-native-install
description: Push Switch ROMs/updates/DLC (including multi-part RAR5 archives) to an Android device over ADB and scan/build them in Peanuts Native programmatically via dev.peanuts.ctl.Command.
---

# Peanuts Native install

Use `scripts/peanuts-install.sh` (in this skill folder) to extract, push, scan, and build Switch games on an ADB-connected device with Peanuts Native (`dev.nxnative.android.peanuts`).

```sh
bash scripts/peanuts-install.sh <folder-or-files...>
```

Environment overrides:
- `ADB`: path to `adb` (default: `adb` on `PATH`, else `$HOME/Library/Android/sdk/platform-tools/adb`).
- `DEVICE`: ADB serial when multiple devices are attached.
- `REMOTE_DIR`: target folder (default: auto-detects `/storage/<sd-id>/Roms/Switch`, falls back to `/sdcard/Roms/Switch`).
- `PKG`: package name (default: `dev.nxnative.android.peanuts`).
- `BUILD`: set `0` to push and scan without starting builds (default: `1`).

## Key facts
- Peanuts Native exposes `dev.peanuts.ctl.Command` on release builds with no UI toggle needed (guarded by `android.permission.DUMP`, which `adb shell` holds).
- Always use `unar` for `.rar` archives; `bsdtar` silently truncates multi-part RAR5 files.
- Never put a trailing space in the remote folder path (e.g. `.../Roms/Switch `); Peanuts Native trims paths and misses the folder.
- Upstream `MainActivity --es add_game` refuses encrypted retail NSPs; always use `dev.peanuts.ctl.Command` (`scan` then `build`) so Peanuts Native uses its imported `prod.keys` and firmware.
- Monitor progress in `/sdcard/Android/data/<PKG>/files/ctl/status.json` or `/sdcard/Android/data/<PKG>/files/build-logs/<TITLE_ID>.log`.

## One-time device setup
Confirm in Peanuts Native before relying on the script:
- `Settings > Console`: `prod.keys` and firmware imported.
- `Settings > Library`: game folder (and build folder if storing builds on SD card) set.
