#!/usr/bin/env bash
# Run ON THE T2 over the palera1n root SSH (port 44) to set/read the T2's own
# NVRAM boolean `enter-tdm-mode`.
#
# Important: the T2 boot-time ioreg NVRAM stats key `02:enter-tdm-mode` comes
# from the T2's own NVRAM (bare `nvram`), not the Mac NVRAM store written with
# `nvram -m`. The Mac-store write (`nvram -m "...:enter-tdm-mode=%01"`) showed
# up in MacEFIManager Data=<01> but the T2 own store still had Present=No.
# Writing the T2 own boolean with `enter-tdm-mode=true` is accepted and shows
# up as <true/>.
#
# Usage: sh t2-tdm-trigger.sh [read|set|clear]
#   read  - read both T2-own and Mac-store values (default)
#   set   - backup T2-own NVRAM XML, set T2-own enter-tdm-mode=true, sync
#   clear - delete the T2-own variable and sync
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
    echo "=== backing up T2 own NVRAM XML to /private/var/root/nvram-t2-before-tdm.plist"
    "$NVRAM" -x -p > /private/var/root/nvram-t2-before-tdm.plist 2>&1 || true
    # Set first, then sync in a separate invocation: nvram executes options in
    # order, so `nvram -s name=value` syncs the old state before setting the new one.
    "$NVRAM" enter-tdm-mode=true
    "$NVRAM" -s
    echo "=== after"
    read_val
    ;;
  clear)
    echo "=== clearing T2 own enter-tdm-mode (bare name)"
    "$NVRAM" -d enter-tdm-mode
    "$NVRAM" -s
    read_val
    ;;
  *)
    echo "usage: $0 [read|set|clear]" >&2
    exit 2
    ;;
esac
