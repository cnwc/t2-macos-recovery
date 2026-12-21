#!/usr/bin/env bash
# Run ON THE T2 over the palera1n root SSH (port 44) to set/read the Apple
# NVRAM boolean `enter-tdm-mode`.
#
# The persistent store is the Mac NVRAM store (`nvram -m`): `enter-tdm-mode=true`
# there reads back as 4-byte data <"true"> and survives a normal reboot, unlike
# the T2-own store (which reports live `02:enter-tdm-mode` stats but does not
# keep the value across reboot). `nvram -m VAR=true` stores the 4-byte "true"
# value; the earlier 1-byte `%01` write persisted but did not trigger TDM.
#
# Usage: sh t2-tdm-trigger.sh [read|set|clear]
#   read  - read T2-own, Mac-store, ioreg stat, and MacEFIUtil values (default)
#   set   - backup Mac snapshot/T2 XML, set Mac-store enter-tdm-mode=true, sync
#   clear - delete the Mac-store and T2-own variables
set -eu

MODE="${1:-read}"
NVRAM="${NVRAM:-/usr/sbin/nvram}"
GUID="7c436110-ab2a-4bbb-a880-fe41995c9f82"
MSTORE_VAR="${GUID}:enter-tdm-mode"
MACE=/usr/bin/MacEFIUtil

read_val() {
  echo "--- T2 own nvram enter-tdm-mode"
  "$NVRAM" -x enter-tdm-mode 2>&1 || true
  echo "--- Mac store nvram -m -x $MSTORE_VAR"
  "$NVRAM" -m -x "$MSTORE_VAR" 2>&1 || true
  echo "--- ioreg NVRAM stats 02:enter-tdm-mode"
  ioreg -l -w0 2>/dev/null | grep -oE '"02:enter-tdm-mode"=\{[^}]*\}' || true
  if [ -x "$MACE" ]; then
    echo "--- MacEFIUtil -v $MSTORE_VAR"
    "$MACE" -v "$MSTORE_VAR" 2>&1 || true
  fi
}

case "$MODE" in
  read)
    read_val
    ;;
  set)
    echo "=== backing up Mac NVRAM snapshot and T2-own NVRAM XML"
    cp -p /private/var/db/NVRAM_NEW.snapshot "/private/var/db/NVRAM_NEW.snapshot.pre-tdm.$(date +%Y%m%d-%H%M%S)" 2>/dev/null || true
    "$NVRAM" -x -p > /private/var/root/nvram-t2-before-tdm.plist 2>&1 || true
    # The Mac NVRAM store is the persistent one. Write 4-byte "true", then sync
    # in a separate invocation/after the assignment. T2-own write is best-effort
    # only; it did not persist across a reboot in testing.
    "$NVRAM" -m "$MSTORE_VAR=true"
    "$NVRAM" -m -s "$MSTORE_VAR=true"
    "$NVRAM" enter-tdm-mode=true 2>/dev/null || true
    "$NVRAM" -s 2>/dev/null || true
    echo "=== after"
    read_val
    ;;
  clear)
    echo "=== clearing Mac-store and T2-own enter-tdm-mode"
    if [ -x "$MACE" ]; then
      "$MACE" -d "$MSTORE_VAR" 2>&1 || true
    fi
    "$NVRAM" -d enter-tdm-mode 2>/dev/null || true
    "$NVRAM" -s 2>/dev/null || true
    read_val
    ;;
  *)
    echo "usage: $0 [read|set|clear]" >&2
    exit 2
    ;;
esac
