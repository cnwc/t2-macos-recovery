#!/usr/bin/env bash
# Revive or erase/restore a T2 Mac over USB from Linux using idevicerestore.
#
# Requirements (install into PATH, e.g. via Nix):
#   nix shell nixpkgs#idevicerestore nixpkgs#libirecovery nixpkgs#usbmuxd nixpkgs#usbutils -c bash
#
# Usage:
#   sudo ./mac-recover.sh [revive|erase]
#
# "revive" keeps SSD data; "erase" performs a full restore and erases it.
# Tested on: MacBook Air 13" 2020 (A2179, MacBookAir9,1, Intel, T2).
# Put the Mac into DFU mode (05ac:1227) when prompted.
set -u

MODE="${1:-revive}"
case "$MODE" in
  revive) ;;
  erase) ;;
  *) echo "usage: $0 [revive|erase]" >&2; exit 2 ;;
esac

if [ "$(id -u)" -ne 0 ]; then
  echo "This needs root to access /dev/bus/usb. Run: sudo $0 $MODE" >&2
  exit 1
fi

IDE="$(command -v idevicerestore || true)"
IRECOVERY="$(command -v irecovery || true)"
USBMUXD="$(command -v usbmuxd || true)"
if [ -z "$IDE" ] || [ -z "$IRECOVERY" ] || [ -z "$USBMUXD" ]; then
  echo "Missing idevicerestore/irecovery/usbmuxd in PATH." >&2
  echo "Try: nix shell nixpkgs#idevicerestore nixpkgs#libirecovery nixpkgs#usbmuxd nixpkgs#usbutils -c bash" >&2
  exit 1
fi

LOG="${MAC_RECOVER_LOG:-$PWD/mac-recover.log}"
CACHE="${MAC_RECOVER_CACHE:-/var/tmp/mac-idevicerestore-cache}"
mkdir -p "$CACHE"
exec > >(tee -a "$LOG") 2>&1
echo
echo "===== $(date -Is) mac-recover start (mode=$MODE) ====="

show_apple() {
  local found=0
  for d in /sys/bus/usb/devices/*; do
    [ -f "$d/idVendor" ] || continue
    if [ "$(cat "$d/idVendor" 2>/dev/null)" = "05ac" ]; then
      echo "Apple USB: $(basename "$d") $(cat "$d/idProduct" 2>/dev/null) $(cat "$d/product" 2>/dev/null) serial=$(cat "$d/serial" 2>/dev/null)"
      found=1
    fi
  done
  [ "$found" -eq 1 ] || echo "No Apple USB device visible."
}

echo "Current USB state:"
show_apple
echo
echo "Target state: 05ac:1227 (T2 DFU mode)."
echo "Keep the USB-C data cable connected to the host and keep the charger attached."
echo "Waiting up to 10 minutes for DFU; put the Mac into DFU now..."
echo "  Force off: hold Power ~10 s, wait 5 s."
echo "  Then: hold Power, immediately add Right Shift + Left Option + Left Control,"
echo "        hold all four ~3 s, release. (Variant: Power 1 s, then add the other three, hold ~8 s.)"

DFU=0
LAST=""
for _ in $(seq 1 600); do
  STATE=""
  for d in /sys/bus/usb/devices/*; do
    [ -f "$d/idVendor" ] || continue
    if [ "$(cat "$d/idVendor" 2>/dev/null)" = "05ac" ]; then
      pid=$(cat "$d/idProduct" 2>/dev/null)
      STATE="$STATE $pid"
      if [ "$pid" = "1227" ]; then
        DFU=1
        echo "*** DFU mode detected: 05ac:1227 on $(basename "$d") ***"
        break 2
      fi
    fi
  done
  if [ "$STATE" != "$LAST" ]; then
    echo "[$(date +%H:%M:%S)] Apple USB PIDs:$STATE"
    LAST="$STATE"
  fi
  sleep 1
done

if [ "$DFU" -ne 1 ]; then
  echo "Timed out waiting for 05ac:1227 DFU mode. Current USB state:"
  show_apple
  exit 2
fi

sleep 1
echo "DFU query:"
"$IRECOVERY" -q 2>&1 || true

# Local usbmuxd helps idevicerestore across restore-mode USB re-enumerations.
"$USBMUXD" -f -v -U root -p >"${MAC_USBMUXD_LOG:-/var/tmp/mac-usbmuxd.log}" 2>&1 &
MUXPID=$!
trap 'kill "$MUXPID" 2>/dev/null || true' EXIT
sleep 1

if [ "$MODE" = "erase" ]; then
  echo "*** Running FULL RESTORE (ERASE, all SSD data will be lost) ***"
  "$IDE" -l -e -y -C "$CACHE"
  RC=$?
else
  echo "*** Running REVIVE (keeps SSD data) ***"
  "$IDE" -l -y -C "$CACHE"
  RC=$?
fi

echo "===== idevicerestore exit code: $RC ====="
echo "USB state after restore:"
show_apple
echo "===== $(date -Is) mac-recover done ====="
exit "$RC"
