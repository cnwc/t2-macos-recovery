#!/usr/bin/env bash
# Run ON THE T2 over the palera1n root SSH (port 44) to set/read the Apple
# NVRAM boolean `enter-tdm-mode` (Apple NVRAM GUID 7C436110-...).
#
# Found in Apple NVRAM data as: enter-tdm-mode — "Enter USB Target Disk Mode",
# type boolean, macOS/Intel. It is read by the T2/Mac boot path (ioreg NVRAM
# stats showed 02:enter-tdm-mode with Read=1).
#
# Usage: sh t2-tdm-trigger.sh [read|set|clear]
#   read  - read current value (default)
#   set   - backup snapshot, write %01, sync, verify via nvram + MacEFIUtil
#   clear - remove the variable (via MacEFIUtil -d) and sync
set -eu

MODE="${1:-read}"
GUID="7c436110-ab2a-4bbb-a880-fe41995c9f82"
VAR="${GUID}:enter-tdm-mode"
NVRAM=/usr/bin/nvram
MACE=/usr/bin/MacEFIUtil

read_val() {
  echo "--- nvram -m -x $VAR"
  "$NVRAM" -m -x "$VAR" 2>&1 || true
  echo "--- MacEFIUtil -v $VAR"
  if [ -x "$MACE" ]; then
    "$MACE" -v "$VAR" 2>&1 || true
  fi
}

case "$MODE" in
  read)
    read_val
    ;;
  set)
    echo "=== backing up NVRAM snapshot first"
    cp -p /private/var/db/NVRAM_NEW.snapshot "/private/var/db/NVRAM_NEW.snapshot.pre-tdm.$(date +%Y%m%d-%H%M%S)" 2>/dev/null || true
    echo "=== before"
    read_val
    "$NVRAM" -m "$VAR=%01"
    "$NVRAM" -m -s "$VAR=%01"
    sleep 1
    echo "=== after"
    read_val
    ;;
  clear)
    echo "=== clearing $VAR"
    if [ -x "$MACE" ]; then
      "$MACE" -d "$VAR" 2>&1 || true
    fi
    # Fallback: nvram delete is not portable; MacEFIUtil -d is the documented path.
    read_val
    ;;
  *)
    echo "usage: $0 [read|set|clear]" >&2
    exit 2
    ;;
esac
