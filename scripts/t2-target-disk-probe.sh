#!/usr/bin/env bash
# Watch USB for the Mac booting into Target Disk Mode (Apple UTDM 05ac:1800).
#
# Usage:
#   ./scripts/t2-target-disk-probe.sh [--once|--wait [seconds]]
#
# Default: --wait 600 (wait up to 10 minutes).
# TDM is expected as 05ac:1800, class dc:02:01, USB BOT/SCSI with Apple-specific LUNs.
# Linux needs an extra driver/lib for the disk; this probe only records what enumerates.
set -uo pipefail

MODE="wait"
WAIT_SECONDS=600
case "${1:---wait}" in
  --once) MODE="once" ;;
  --wait) MODE="wait" ;;
  -h|--help)
    echo "usage: $0 [--once|--wait [seconds]]"
    exit 0
    ;;
  *) WAIT_SECONDS="${1}" ;;
esac
case "${2:-}" in
  "") ;;
  *) WAIT_SECONDS="${2}" ;;
esac

sysfs=/sys/bus/usb/devices
last_state=""
last_pid=""

describe_dev() {
  local dev="$1"
  printf '  path=%s idVendor=%s idProduct=%s speed=%s version=%s\n' \
    "$(basename "$dev")" \
    "$(cat "$dev/idVendor" 2>/dev/null || echo '?')" \
    "$(cat "$dev/idProduct" 2>/dev/null || echo '?')" \
    "$(cat "$dev/speed" 2>/dev/null || echo '?')" \
    "$(cat "$dev/version" 2>/dev/null || echo '?')"
  printf '    manufacturer=%s product=%s serial=%s\n' \
    "$(cat "$dev/manufacturer" 2>/dev/null || echo '?')" \
    "$(cat "$dev/product" 2>/dev/null || echo '?')" \
    "$(cat "$dev/serial" 2>/dev/null || echo '?')"
  printf '    class=%s:%s:%s   bDeviceClass=%s bDeviceSubClass=%s bDeviceProtocol=%s\n' \
    "$(cat "$dev/bDeviceClass" 2>/dev/null || echo '?')" \
    "$(cat "$dev/bDeviceSubClass" 2>/dev/null || echo '?')" \
    "$(cat "$dev/bDeviceProtocol" 2>/dev/null || echo '?')" \
    "$(cat "$dev/bDeviceClass" 2>/dev/null || echo '?')" \
    "$(cat "$dev/bDeviceSubClass" 2>/dev/null || echo '?')" \
    "$(cat "$dev/bDeviceProtocol" 2>/dev/null || echo '?')"
  local intf
  for intf in "$dev":*.*; do
    [ -d "$intf" ] || continue
    printf '    interface %s class=%s:%s:%s driver=%s\n' \
      "$(basename "$intf")" \
      "$(cat "$intf/bInterfaceClass" 2>/dev/null || echo '?')" \
      "$(cat "$intf/bInterfaceSubClass" 2>/dev/null || echo '?')" \
      "$(cat "$intf/bInterfaceProtocol" 2>/dev/null || echo '?')" \
      "$(basename "$(readlink -f "$intf/driver" 2>/dev/null)" 2>/dev/null || echo none)"
  done
}

list_apple() {
  local dev pid found=0
  for dev in "$sysfs"/*; do
    [ -f "$dev/idVendor" ] || continue
    [ "$(cat "$dev/idVendor" 2>/dev/null)" = "05ac" ] || continue
    found=1
    pid="$(cat "$dev/idProduct" 2>/dev/null || echo '?')"
    case "$pid" in
      1227) label="DFU mode" ;;
      1281) label="recovery mode" ;;
      8600) label="T2 Controller / NCM" ;;
      1800) label="Target Disk Mode (Apple UTDM)" ;;
      7302) label="Macintosh Billboard (TDM USB2/alt-mode side channel; UTDM expects 1800 on USB3)" ;;
      4141) label="PongoOS USB device" ;;
      *) label="Apple USB" ;;
    esac
    echo "  $label: pid=$pid device=$(basename "$dev") speed=$(cat "$dev/speed" 2>/dev/null || echo '?')"
  done
  [ "$found" -eq 1 ] || echo '  (no Apple USB device visible)'
}

state_sig() {
  local dev devs=""
  for dev in "$sysfs"/*; do
    [ -f "$dev/idVendor" ] || continue
    [ "$(cat "$dev/idVendor" 2>/dev/null)" = "05ac" ] || continue
    devs="$devs $(cat "$dev/idProduct" 2>/dev/null || echo '?')"
  done
  echo "$devs"
}

echo "===== $(date -Is) Target Disk Mode probe (mode=$MODE) ====="
echo "Current Apple USB state:"
list_apple
last_state="$(state_sig)"

check_once() {
  local dev pid intf speed
  for dev in "$sysfs"/*; do
    [ -f "$dev/idVendor" ] || continue
    [ "$(cat "$dev/idVendor" 2>/dev/null)" = "05ac" ] || continue
    pid="$(cat "$dev/idProduct" 2>/dev/null || echo '?')"
    if [ "$pid" = "1800" ]; then
      echo
      echo "*** Apple USB Target Disk Mode detected (05ac:1800) ***"
      describe_dev "$dev"
      speed="$(cat "$dev/speed" 2>/dev/null || echo '?')"
      case "$speed" in
        480|12|1|1.5|'?') echo "WARNING: speed=$speed; USB UTDM normally needs USB3 (5 Gbit/s or faster) cable/port." ;;
      esac
      echo
      echo "Block devices seen by Linux:"
      if command -v lsblk >/dev/null 2>&1; then
        lsblk -o NAME,SIZE,MODEL,TRAN,FSTYPE,LABEL,MOUNTPOINTS 2>/dev/null || lsblk 2>/dev/null || true
      else
        ls -l /sys/class/block 2>/dev/null || true
      fi
      echo
      echo "Driver/status:"
      if command -v modinfo >/dev/null 2>&1; then
        modinfo apple_utdm 2>&1 | head -3 || true
      fi
      journalctl -k -n 120 --no-pager 2>/dev/null | grep -iE '05ac|1800|apple|utdm|usb-storage|scsi' | tail -30 || true
      return 0
    fi
  done
  return 1
}

if [ "$MODE" = "once" ]; then
  check_once && exit 0
  echo "Not in Target Disk Mode."
  echo "On the Mac: force off (hold Power ~10 s, wait 5 s), connect USB-C to the PC,"
  echo "press Power and immediately hold T until the Target Disk Mode screen appears."
  exit 1
fi

echo "Waiting up to ${WAIT_SECONDS}s for 05ac:1800 (Target Disk Mode)..."
echo "On the Mac: force off (hold Power ~10 s, wait 5 s), connect USB-C to the PC,"
echo "press Power and immediately hold T until the Target Disk Mode screen appears."
elapsed=0
while [ "$elapsed" -lt "$WAIT_SECONDS" ]; do
  cur_state="$(state_sig)"
  if [ "$cur_state" != "$last_state" ]; then
    echo "[$(date +%H:%M:%S)] Apple USB PIDs:$cur_state"
    list_apple
    last_state="$cur_state"
  fi
  if check_once; then
    exit 0
  fi
  sleep 1
  elapsed=$((elapsed + 1))
done

echo "Timed out waiting for Target Disk Mode. Current state:"
list_apple
echo "If a Mac is visible with another PID: the Mac did not enter TDM, or the cable/port is not"
echo "presenting USB3; check the Mac screen and try a USB3/Thunderbolt USB-C cable."
exit 2
