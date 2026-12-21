#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -lt 1 ]; then
  echo "usage: $0 <folder-or-files...>" >&2
  exit 1
fi

PKG="${PKG:-dev.nxnative.android.peanuts}"
BUILD="${BUILD:-1}"
ADB="${ADB:-}"
if [ -z "$ADB" ]; then
  if command -v adb >/dev/null 2>&1; then
    ADB="$(command -v adb)"
  elif [ -x "$HOME/Library/Android/sdk/platform-tools/adb" ]; then
    ADB="$HOME/Library/Android/sdk/platform-tools/adb"
  else
    echo "error: adb not found" >&2
    exit 1
  fi
fi

ADB_ARGS=()
if [ -n "${DEVICE:-}" ]; then
  ADB_ARGS=(-s "$DEVICE")
fi

adb_cmd() { "$ADB" "${ADB_ARGS[@]}" "$@"; }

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

extract_archive() {
  local src="$1"
  local lower
  lower="$(printf '%s' "$src" | tr '[:upper:]' '[:lower:]')"
  case "$lower" in
    *.part[0-9]*.rar)
      if ! printf '%s' "$lower" | grep -Eq '\.part0*1\.rar$'; then
        return 0
      fi
      command -v unar >/dev/null 2>&1 || { echo "error: unar required for RAR archives" >&2; exit 1; }
      unar -f -o "$STAGE" "$src"
      ;;
    *.rar)
      command -v unar >/dev/null 2>&1 || { echo "error: unar required for RAR archives" >&2; exit 1; }
      unar -f -o "$STAGE" "$src"
      ;;
    *.zip)
      unzip -o -d "$STAGE" "$src"
      ;;
  esac
}

collect_input() {
  local p="$1"
  if [ -d "$p" ]; then
    while IFS= read -r -d '' f; do
      collect_file "$f"
    done < <(find "$p" -type f -print0)
  elif [ -f "$p" ]; then
    collect_file "$p"
  else
    echo "error: not found: $p" >&2
    exit 1
  fi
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
  collect_input "$arg"
done

while IFS= read -r -d '' f; do
  ROM_FILES+=("$f")
done < <(find "$STAGE" -type f \( -iname '*.nsp' -o -iname '*.xci' -o -iname '*.nsz' -o -iname '*.xcz' -o -iname '*.nup' \) -print0)

if [ "${#ROM_FILES[@]}" -eq 0 ]; then
  echo "error: no game files found" >&2
  exit 1
fi

echo "Pushing ${#ROM_FILES[@]} file(s) to $REMOTE_DIR"
adb_cmd shell "mkdir -p '$REMOTE_DIR'"
for f in "${ROM_FILES[@]}"; do
  echo "  -> $(basename "$f")"
  adb_cmd push "$f" "$REMOTE_DIR/"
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

while IFS=$'\t' read -r tid name; do
  [ -z "$tid" ] && continue
  BID="build-$tid-$(date +%s)"
  echo "Queueing build: $name ($tid)"
  adb_cmd shell am start -n "$PKG/dev.peanuts.ctl.Command" -e cmd build -e title_id "$tid" -e id "$BID" >/dev/null
  sleep 2
done <<< "$TO_BUILD"

echo "Build(s) queued. Monitor: adb shell cat '$STATUS_PATH'"
