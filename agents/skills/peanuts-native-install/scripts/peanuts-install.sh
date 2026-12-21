#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -lt 1 ]; then
  echo "usage: $0 <folder-or-files...>" >&2
  exit 1
fi

PKG="${PKG:-dev.nxnative.android.peanuts}"
BUILD="${BUILD:-1}"
CLEANUP="${CLEANUP:-1}"
HOST_BUILD="${HOST_BUILD:-1}"
FALLBACK="${FALLBACK:-1}"
DRY_RUN="${DRY_RUN:-0}"

# Locate adb across macOS, Linux, and Windows Git Bash.
ADB="${ADB:-}"
if [ -z "$ADB" ]; then
  if command -v adb >/dev/null 2>&1; then
    ADB="$(command -v adb)"
  elif [ -x "$HOME/Library/Android/sdk/platform-tools/adb" ]; then
    ADB="$HOME/Library/Android/sdk/platform-tools/adb"
  elif [ -n "${LOCALAPPDATA:-}" ] && [ -x "$LOCALAPPDATA/Android/Sdk/platform-tools/adb.exe" ]; then
    ADB="$LOCALAPPDATA/Android/Sdk/platform-tools/adb.exe"
  else
    echo "error: adb not found" >&2
    exit 1
  fi
fi

ADB_ARGS=()
if [ -n "${DEVICE:-}" ]; then
  ADB_ARGS=(-s "$DEVICE")
fi

adb_cmd() { "$ADB" ${ADB_ARGS[@]+"${ADB_ARGS[@]}"} "$@"; }

if ! adb_cmd get-state >/dev/null 2>&1; then
  echo "error: no ready ADB device" >&2
  exit 1
fi

# Auto-detect SD card if REMOTE_DIR not specified; never use a trailing space.
if [ -z "${REMOTE_DIR:-}" ]; then
  SD_ID="$(adb_cmd shell 'for d in /storage/*; do n=$(basename "$d"); [ "$n" != "emulated" ] && [ "$n" != "self" ] && [ -d "$d" ] && echo "$n" && break; done' | tr -d '\r')"
  if [ -n "$SD_ID" ]; then
    REMOTE_DIR="/storage/$SD_ID/Roms/Switch"
  else
    REMOTE_DIR="/sdcard/Roms/Switch"
  fi
fi

case "$REMOTE_DIR" in
  *" ") echo "error: REMOTE_DIR has a trailing space: '$REMOTE_DIR'" >&2; exit 1 ;;
esac

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/peanuts-install.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

ROM_FILES=()

extract_rar() {
  local src="$1"
  if command -v unar >/dev/null 2>&1; then
    unar -f -o "$STAGE" "$src"
  elif command -v 7z >/dev/null 2>&1; then
    7z x -y "-o$STAGE" "$src"
  else
    echo "error: unar (or 7z) required for RAR archives" >&2
    exit 1
  fi
}

extract_archive() {
  local src="$1"
  local lower
  lower="$(printf '%s' "$src" | tr '[:upper:]' '[:lower:]')"
  case "$lower" in
    *.part[0-9]*.rar)
      if ! printf '%s' "$lower" | grep -Eq '\.part0*1\.rar$'; then
        return 0
      fi
      extract_rar "$src"
      ;;
    *.rar)
      extract_rar "$src"
      ;;
    *.zip)
      unzip -o -d "$STAGE" "$src"
      ;;
  esac
}

collect_file() {
  local f="$1"
  local lower
  lower="$(printf '%s' "$f" | tr '[:upper:]' '[:lower:]')"
  case "$lower" in
    *.nsp|*.xci|*.nsz|*.xcz|*.nup)
      ROM_FILES+=("$f")
      ;;
    *.rar|*.zip)
      extract_archive "$f"
      ;;
  esac
}

for arg in "$@"; do
  if [ -d "$arg" ]; then
    while IFS= read -r -d '' f; do
      collect_file "$f"
    done < <(find "$arg" -type f -print0)
  elif [ -f "$arg" ]; then
    collect_file "$arg"
  else
    echo "error: not found: $arg" >&2
    exit 1
  fi
done

while IFS= read -r -d '' f; do
  ROM_FILES+=("$f")
done < <(find "$STAGE" -type f \( -iname '*.nsp' -o -iname '*.xci' -o -iname '*.nsz' -o -iname '*.xcz' -o -iname '*.nup' \) -print0)

if [ "${#ROM_FILES[@]}" -eq 0 ]; then
  echo "error: no game files found" >&2
  exit 1
fi

find_peanuts_repo() {
  local c
  for c in "${PEANUTS_REPO:-}" "$HOME/Documents/github/peanuts-native" "$HOME/github/peanuts-native" "$HOME/peanuts-native"; do
    if [ -n "$c" ] && [ -f "$c/peanuts/scripts/peanuts_build.py" ]; then
      printf '%s\n' "$c"
      return 0
    fi
  done
  return 1
}

pull_device_keys() {
  local dest="$1"
  local remote
  for remote in \
    /storage/emulated/0/PeanutsSetup/prod.keys \
    /storage/emulated/0/Android/data/dev.eden.eden_emulator/files/keys/prod.keys \
    /sdcard/PeanutsSetup/prod.keys \
    /sdcard/switch/prod.keys; do
    if adb_cmd shell "[ -f '$remote' ]" >/dev/null 2>&1; then
      echo "Pulling prod.keys from device ($remote) -> $dest"
      mkdir -p "$(dirname "$dest")"
      if adb_cmd pull "$remote" "$dest" >/dev/null 2>&1; then
        chmod 600 "$dest" 2>/dev/null || true
        return 0
      fi
    fi
  done
  return 1
}

try_host_build() {
  local repo keys launcher
  repo="$(find_peanuts_repo)" || { echo "Host builder repo not found."; return 1; }
  keys="${NX_KEYS:-$HOME/.switch/prod.keys}"
  if [ ! -f "$keys" ]; then
    pull_device_keys "$keys" || { echo "prod.keys not found at $keys or on device."; return 1; }
  fi

  case "$(uname -s)" in
    Darwin) launcher="$repo/peanuts/scripts/peanuts-build.command" ;;
    MINGW*|MSYS*|CYGWIN*) launcher="$repo/peanuts/scripts/peanuts-build.bat" ;;
    *) launcher="$repo/peanuts/scripts/peanuts-build.sh" ;;
  esac
  [ -f "$launcher" ] || { echo "Host launcher missing: $launcher"; return 1; }

  export PATH="$(dirname "$ADB"):$HOME/.dotnet:$PATH"
  if [ -z "${PEANUTS_DOTNET_SDK:-}" ] && [ -x "$HOME/.dotnet/dotnet" ]; then
    export PEANUTS_DOTNET_SDK="$HOME/.dotnet/dotnet"
  fi
  if [ -n "${DEVICE:-}" ]; then
    export ANDROID_SERIAL="$DEVICE"
  fi

  local args=("${ROM_FILES[@]}" --keys "$keys" --dest "$REMOTE_DIR")
  if [ "$DRY_RUN" = "1" ]; then
    args+=(--dry-run)
  else
    args+=(--push)
  fi

  echo "Running host build via $launcher..."
  case "$launcher" in
    *.bat) cmd.exe //c "$(cygpath -w "$launcher")" "${args[@]}" ;;
    *) "$launcher" "${args[@]}" ;;
  esac
}

if [ "$HOST_BUILD" = "1" ]; then
  if try_host_build; then
    if [ "$DRY_RUN" != "1" ]; then
      adb_cmd shell am start -n "$PKG/dev.peanuts.ctl.Command" -e cmd scan -e id "scan-$(date +%s)" >/dev/null 2>&1 || true
    fi
    echo "Host build completed."
    exit 0
  fi
  if [ "$FALLBACK" != "1" ]; then
    echo "error: host build failed and FALLBACK=0" >&2
    exit 1
  fi
  echo "Falling back to on-device build..."
fi

if [ "$DRY_RUN" = "1" ]; then
  echo "DRY_RUN=1 set; skipping on-device push/build."
  exit 0
fi

echo "Pushing ${#ROM_FILES[@]} file(s) to $REMOTE_DIR"
adb_cmd shell "mkdir -p '$REMOTE_DIR'"
PUSHED_REMOTE=()
for f in "${ROM_FILES[@]}"; do
  base="$(basename "$f")"
  echo "  -> $base"
  adb_cmd push "$f" "$REMOTE_DIR/"
  PUSHED_REMOTE+=("$REMOTE_DIR/$base")
done

STATUS_PATH="/sdcard/Android/data/$PKG/files/ctl/status.json"
SCAN_ID="scan-$(date +%s)"
echo "Triggering library rescan ($SCAN_ID)..."
adb_cmd shell am start -n "$PKG/dev.peanuts.ctl.Command" -e cmd scan -e id "$SCAN_ID" >/dev/null

# Wait for scan command completion and scanning=false.
for _ in $(seq 1 60); do
  JSON="$(adb_cmd shell "cat '$STATUS_PATH' 2>/dev/null" || true)"
  if [ -n "$JSON" ]; then
    STATE="$(printf '%s' "$JSON" | python3 -c '
import json, sys
tok = sys.argv[1]
d = json.loads(sys.stdin.read())
lr = d.get("last_result") or {}
scanning = ((d.get("screen") or {}).get("home") or {}).get("scanning")
if lr.get("id") == tok and not lr.get("pending") and not scanning:
    print("DONE")
elif lr.get("id") == tok and not lr.get("pending") and lr.get("ok") is False:
    print("ERR:" + str(lr.get("message") or lr.get("error")))
' "$SCAN_ID" 2>/dev/null || true)"
    case "$STATE" in
      DONE) break ;;
      ERR:*) echo "error: scan failed: ${STATE#ERR:}" >&2; exit 1 ;;
    esac
  fi
  sleep 2
done

JSON="$(adb_cmd shell "cat '$STATUS_PATH' 2>/dev/null")"
TO_BUILD="$(printf '%s' "$JSON" | python3 -c '
import json, sys
d = json.loads(sys.stdin.read())
for row in d.get("library") or []:
    if row.get("state") == "build":
        print(f"{row.get(\"title_id\")}\t{row.get(\"name\")}")
')"

if [ -z "$TO_BUILD" ]; then
  echo "No games need building."
  exit 0
fi

echo "Games needing build:"
printf '%s\n' "$TO_BUILD"

if [ "$BUILD" = "0" ]; then
  echo "BUILD=0 set; skipping build trigger."
  exit 0
fi

QUEUED_IDS=()
while IFS=$'\t' read -r tid name; do
  [ -z "$tid" ] && continue
  BID="build-$tid-$(date +%s)"
  echo "Queueing build: $name ($tid)"
  adb_cmd shell am start -n "$PKG/dev.peanuts.ctl.Command" -e cmd build -e title_id "$tid" -e id "$BID" >/dev/null
  QUEUED_IDS+=("$tid")
  sleep 2
done <<< "$TO_BUILD"

if [ "$CLEANUP" = "1" ] && [ "${#QUEUED_IDS[@]}" -gt 0 ]; then
  echo "Waiting for build(s) to finish before deleting pushed source files..."
  ALL_READY=0
  for _ in $(seq 1 360); do
    JSON="$(adb_cmd shell "cat '$STATUS_PATH' 2>/dev/null" || true)"
    if [ -n "$JSON" ]; then
      STATE="$(printf '%s' "$JSON" | python3 -c '
import json, sys
want = set(sys.argv[1:])
d = json.loads(sys.stdin.read())
rows = {r.get("title_id"): r.get("state") for r in (d.get("library") or [])}
b = d.get("build") or {}
if b.get("failed") and b.get("title_id") in want:
    print("FAIL:" + str(b.get("error") or b.get("code")))
elif all(rows.get(t) == "ready" for t in want):
    print("READY")
' "${QUEUED_IDS[@]}" 2>/dev/null || true)"
      case "$STATE" in
        READY) ALL_READY=1; break ;;
        FAIL:*) echo "warning: build failed (${STATE#FAIL:}); keeping pushed files." >&2; break ;;
      esac
    fi
    sleep 10
  done
  if [ "$ALL_READY" = "1" ]; then
    echo "Deleting pushed source files from $REMOTE_DIR..."
    for rf in "${PUSHED_REMOTE[@]}"; do
      adb_cmd shell "rm -f '$rf'"
    done
    echo "Cleanup complete."
  else
    echo "warning: builds not confirmed ready; keeping pushed files in $REMOTE_DIR." >&2
  fi
else
  echo "Build(s) queued. Monitor: adb shell cat '$STATUS_PATH'"
fi
