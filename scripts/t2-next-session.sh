#!/usr/bin/env bash
# Host-side launcher for the next T2 root session.
#
# It waits for DFU, runs palera1n, patches/loads cdc_ncm, brings up the T2 link,
# pushes t2-root-probe.sh and t2-set-boot-policy.sh over SSH (port 44, root/alpine),
# runs the requested mode, and pulls the NVRAM snapshot back for inspection.
#
# You must physically put the Mac into DFU. Nothing is rebooted automatically.
# palera1n runs with -T by default so an unauthenticated telnetd on the USB
# NCM link (port 46) is available as a fallback if built-in SSH (port 44) is
# unavailable; the helper then loads the persistent dropbear payload from
# /private/var/g6-persist. Set PALERA1N_TELNETD=0 to disable this.
#
# Usage:
#   PALERA1N=/path/to/palera1n ./scripts/t2-next-session.sh [probe|apply]
#
# Env: PALERA1N, PALERA1N_TIMEOUT (default 180s), PALERA1N_TELNETD (default 1),
#      PYTHON (auto-detected), T2_SSH_SOCK, T2_SNAPSHOT_DIR, T2_ADDR
#      (override link-local), T2_LOG (default /tmp/t2-next-session.log),
#      SUDO_ASKPASS and SSH_ASKPASS for unattended runs.
# Modes: probe (inspect MacEFIUtil/USB/policy), apply (write documented pair).
set -euo pipefail

MODE="${1:-probe}"
case "$MODE" in
  probe|apply) ;;
  regen) echo "regen disabled: MacEFIUtil -r restores an NVRAM file, not regeneration; see docs/07-macefiutil.md" >&2; exit 2 ;;
  *) echo "usage: $0 [probe|apply]" >&2; exit 2 ;;
esac

HERE="$(cd "$(dirname "$0")" && pwd)"
PALERA1N="${PALERA1N:-palera1n}"
PALERA1N_TIMEOUT="${PALERA1N_TIMEOUT:-180}"
PALERA1N_TELNETD="${PALERA1N_TELNETD:-1}"
PYTHON="${PYTHON:-}"
if [ -z "$PYTHON" ]; then
  if command -v python3 >/dev/null 2>&1; then
    PYTHON="$(command -v python3)"
  elif command -v nix >/dev/null 2>&1; then
    PYTHON="$(nix eval --raw nixpkgs#python3.outPath 2>/dev/null || true)/bin/python3"
  fi
fi
[ -x "$PYTHON" ] || { echo "python3 not found; set PYTHON=/path/to/python3 or run inside 'nix shell nixpkgs#python3'" >&2; exit 1; }
SOCK="${T2_SSH_SOCK:-/tmp/t2-root-ssh.sock}"
SNAP_DIR="${T2_SNAPSHOT_DIR:-$PWD/t2-snapshots}"
LOG="${T2_LOG:-/tmp/t2-next-session.log}"
exec > >(tee -a "$LOG") 2>&1
echo "===== $(date -Is) t2-next-session $MODE (log: $LOG) ====="

if [ "$(id -u)" -eq 0 ]; then
  echo "Run this as your regular user; it calls sudo only for palera1n/modules." >&2
  exit 1
fi
command -v sudo >/dev/null || { echo "sudo required" >&2; exit 1; }
SUDO_CMD=(sudo)
if [ -n "${SUDO_ASKPASS:-}" ]; then
  SUDO_CMD=(sudo -A)
fi
[ -x "$PALERA1N" ] || PALERA1N="$(command -v "$PALERA1N" || true)"
[ -x "$PALERA1N" ] || { echo "palera1n binary not found; set PALERA1N=/path/to/palera1n" >&2; exit 1; }
mkdir -p "$SNAP_DIR"

has_apple_pid() {
  local want="$1" d
  for d in /sys/bus/usb/devices/*; do
    [ -f "$d/idVendor" ] || continue
    [ "$(cat "$d/idVendor" 2>/dev/null)" = "05ac" ] || continue
    [ "$(cat "$d/idProduct" 2>/dev/null)" = "$want" ] && return 0
  done
  return 1
}

find_t2_iface() {
  local d dev real parent
  for d in /sys/class/net/*; do
    dev="${d##*/}"
    real="$(readlink -f "$d/device" 2>/dev/null || true)"
    [ -n "$real" ] || continue
    parent="$(dirname "$real")"
    [ -r "$parent/idVendor" ] || continue
    [ "$(cat "$parent/idVendor" 2>/dev/null)" = "05ac" ] || continue
    echo "$dev"
    return 0
  done
  return 1
}

echo "Waiting for T2 DFU (05ac:1227), up to 10 minutes..."
echo "  Force off: hold Power ~10 s, wait 5 s."
echo "  Then: hold Power, add Right Shift + Left Option + Left Control, hold ~3 s, release."
for _ in $(seq 1 600); do
  has_apple_pid 1227 && break
  sleep 1
done
if ! has_apple_pid 1227; then
  echo "Timed out waiting for DFU." >&2
  exit 2
fi
echo "DFU detected; running palera1n (timeout ${PALERA1N_TIMEOUT}s, telnetd=${PALERA1N_TELNETD})..."
PALERA1N_ARGS=(-f)
if [ "$PALERA1N_TELNETD" = "1" ]; then
  PALERA1N_ARGS+=(-T)
fi
PALERA1N_ARGS+=(-v)
set +e
timeout --kill-after=5s "${PALERA1N_TIMEOUT}s" "${SUDO_CMD[@]}" "$PALERA1N" "${PALERA1N_ARGS[@]}"
PALERA1N_RC=$?
set -e
if [ "$PALERA1N_RC" -ne 0 ]; then
  echo
  echo "palera1n failed or timed out (exit $PALERA1N_RC)."
  echo "The Mac most likely dropped off USB before reconnecting (check its screen;"
  echo "keep the charger attached, force off, and re-enter DFU). Nothing was changed"
  echo "on the T2 NVRAM by this attempt. Re-run this launcher after DFU returns."
  exit "$PALERA1N_RC"
fi

echo "Waiting for T2 USB device (05ac:8600)..."
for _ in $(seq 1 90); do
  has_apple_pid 8600 && break
  sleep 1
done
has_apple_pid 8600 || {
  echo "T2 USB device (05ac:8600) did not appear. Check the USB state;"
  echo "the T2 may need another palera1n run from DFU." >&2
  exit 1
}
echo "T2 USB 05ac:8600 present; loading patched cdc_ncm..."

MODPATH="$(modinfo -n cdc_ncm 2>/dev/null || true)"
if [ -z "$MODPATH" ]; then
  echo "Cannot locate cdc_ncm module (modinfo failed)." >&2
  exit 1
fi
PATCH_DIR="$(mktemp -d /tmp/t2-cdc-ncm.XXXXXX)"
PATCHED_KO="$PATCH_DIR/cdc_ncm_patched.ko"
"$PYTHON" "$HERE/patch-cdc-ncm.py" --module "$MODPATH" --out "$PATCHED_KO"
"${SUDO_CMD[@]}" rmmod cdc_mbim cdc_wdm cdc_ncm 2>/dev/null || true
"${SUDO_CMD[@]}" insmod "$PATCHED_KO"
sleep 1

echo "Waiting for T2 NCM interface..."
IFACE=""
for _ in $(seq 1 30); do
  IFACE="$(find_t2_iface || true)"
  [ -n "$IFACE" ] && break
  sleep 1
done
[ -n "$IFACE" ] || {
  echo "T2 NCM network interface did not appear after loading patched cdc_ncm." >&2
  exit 1
}
echo "Interface: $IFACE"
"$HERE/t2-link.sh" "$IFACE"

ping -6 -c 1 -W 1 "ff02::1%$IFACE" >/dev/null 2>&1 || true
T2_ADDR="${T2_ADDR:-$(ip -6 neigh show dev "$IFACE" | awk '$1 ~ /^fe80::/ {print $1; exit}')}"
if [ -z "$T2_ADDR" ]; then
  echo "Could not discover T2 link-local; ping ff02::1%$IFACE and set T2_ADDR=..." >&2
  exit 1
fi
echo "T2 address: ${T2_ADDR}%${IFACE} (SSH port 44; password: alpine)"

rm -f "$SOCK"
DEST="${T2_ADDR}%${IFACE}"
SSH_OPTS=(-6 -p 44 -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null -o PreferredAuthentications=password -o PubkeyAuthentication=no -o ConnectTimeout=5 -o ControlMaster=yes -o ControlPersist=600 -S "$SOCK")

port_open() {
  "$PYTHON" - "$T2_ADDR" "$IFACE" "$1" <<'PYPROBE'
import socket, sys
addr, iface, port = sys.argv[1], sys.argv[2], int(sys.argv[3])
s = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
s.settimeout(1.0)
try:
    s.connect((addr, port, 0, socket.if_nametoindex(iface)))
except OSError:
    sys.exit(1)
finally:
    s.close()
PYPROBE
}

echo "Waiting for T2 SSH port 44 (up to 45s)..."
for _ in $(seq 1 45); do
  port_open 44 && break
  sleep 1
done
if ! port_open 44; then
  if [ "$PALERA1N_TELNETD" != "1" ]; then
    echo "SSH port 44 is unavailable and PALERA1N_TELNETD is disabled." >&2
    echo "Re-run with PALERA1N_TELNETD=1 (-T) or restore built-in dropbear." >&2
    exit 1
  fi
  echo "Waiting for telnet port 46 (up to 20s)..."
  for _ in $(seq 1 20); do
    port_open 46 && break
    sleep 1
  done
  if ! port_open 46; then
    echo "Neither SSH port 44 nor telnet port 46 is available." >&2
    exit 1
  fi
  echo "SSH port 44 unavailable; bootstrapping the persistent dropbear payload via telnet port 46..."
  "$PYTHON" "$HERE/t2-telnet-exec.py" --addr "$T2_ADDR" --iface "$IFACE" --port 46 --timeout 10 <<'EOS'
if [ -x /private/var/g6-persist/dropbear ]; then
  /cores/binpack/bin/launchctl load /private/var/g6-persist/com.g6.dropbear.plist 2>/dev/null || true
  sleep 1
fi
EOS
  for _ in $(seq 1 20); do
    port_open 44 && break
    sleep 1
  done
  if ! port_open 44; then
    echo "Telnet bootstrap did not bring up SSH port 44." >&2
    exit 1
  fi
fi

echo "Opening master SSH (enter alpine at the password prompt, or set SSH_ASKPASS)..."
ssh "${SSH_OPTS[@]}" "root@$DEST" 'echo T2_OK; uname -a'

ssh_t2() { ssh -6 -p 44 -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null -S "$SOCK" "root@$DEST" "$@"; }

if [ "$PALERA1N_TELNETD" = "1" ]; then
  # Close the unauthenticated telnetd once SSH is up. Do not use -w; it would
  # write a persistent disabled override into /private/var.
  ssh_t2 '/cores/binpack/bin/launchctl bootout system/telnetd 2>/dev/null || true'
fi

ssh_t2 'cat > /private/var/root/t2-root-probe.sh && chmod 755 /private/var/root/t2-root-probe.sh' < "$HERE/t2-root-probe.sh"
ssh_t2 'cat > /private/var/root/t2-set-boot-policy.sh && chmod 755 /private/var/root/t2-set-boot-policy.sh' < "$HERE/t2-set-boot-policy.sh"

echo "Running mode: $MODE"
ssh_t2 "sh /private/var/root/t2-root-probe.sh $MODE"

STAMP="$(date +%Y%m%d-%H%M%S)"
OUT="$SNAP_DIR/NVRAM_NEW.snapshot.$MODE.$STAMP"
ssh_t2 'cat /private/var/db/NVRAM_NEW.snapshot' > "$OUT" || true
if [ -s "$OUT" ]; then
  echo "Pulled snapshot: $OUT"
  "$PYTHON" "$HERE/parse-t2-nvram-snapshot.py" "$OUT" || true
else
  echo "Snapshot pull failed or empty (file may be missing)."
  rm -f "$OUT"
fi

echo
echo "Done. Reboot the Mac and test Option -> Startup Manager; report picker/globe/black."
echo "The T2 SSH socket remains at $SOCK for ControlPersist if you need another command."
