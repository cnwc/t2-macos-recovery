#!/bin/sh
# Run ON THE T2 over palera1n root SSH (port 44) to probe MacEFIUtil / USB /
# NVRAM policy on the next session.
#
# Usage:
#   sh t2-root-probe.sh probe    # backup NVRAM, MacEFIUtil help/-v, USB, policy
#   sh t2-root-probe.sh apply    # restore documented known-good policy pair
#
# regen is intentionally refused: MacEFIUtil v0.2.9 -r is 'Restoring NVRAM
# file' (restoreNVRAMFromFile), not regeneration. See docs/07-macefiutil.md.
set -u

MODE="${1:-probe}"
SNAP=/private/var/db/NVRAM_NEW.snapshot
BACKUP=/private/var/root/NVRAM_NEW.snapshot.preprobe
G_SEC="94b73556-2197-4702-82a8-3e1337dafbfb"
G_START="5eeb160f-45fb-4ce9-b4e3-610359abf6f8"

if [ "$(id -u)" -ne 0 ]; then
  echo "Run as root on the T2." >&2
  exit 1
fi

find_mace() {
  MACE=""
  for p in MacEFIUtil /usr/bin/MacEFIUtil /usr/sbin/MacEFIUtil /usr/local/bin/MacEFIUtil /bin/MacEFIUtil; do
    if [ -x "$p" ]; then MACE="$p"; return; fi
  done
  if command -v MacEFIUtil >/dev/null 2>&1; then
    MACE="$(command -v MacEFIUtil)"
  fi
}

backup_snapshot() {
  if [ -f "$SNAP" ]; then
    cp -p "$SNAP" "$BACKUP"
    echo "Backed up snapshot -> $BACKUP"
    ls -l "$SNAP" "$BACKUP"
  else
    echo "WARNING: $SNAP does not exist"
  fi
}

show_policy() {
  echo "=== nvram -m policy values ==="
  for v in \
    "$G_SEC:AppleSecureBootPolicy" \
    "$G_SEC:AppleSecureBootUefiPolicy" \
    "$G_START:StartupManagerPolicy" \
    "7c436110-ab2a-4bbb-a880-fe41995c9f82:efi-boot-device" \
    "7c436110-ab2a-4bbb-a880-fe41995c9f82:efi-boot-device-data" \
    "7c436110-ab2a-4bbb-a880-fe41995c9f82:efi-boot-next" \
    "4d1ede05-38c7-4a6a-9cc6-4bcca8b38c14:recovery-boot-mode"; do
    echo "--- $v"
    nvram -m -x "$v" 2>&1 || true
  done
  echo "=== MacEFIManager policy properties ==="
  ioreg -p IOService -r -c MacEFIManager -l -w0 2>/dev/null | grep -E 'AppleSecureBootPolicy =|RecoveryPolicy' || true
}

probe_usb() {
  echo "=== T2 view of disks / USB storage ==="
  if command -v diskutil >/dev/null 2>&1; then
    diskutil list 2>&1 || true
  else
    ls -l /dev/disk* 2>/dev/null || true
  fi
  echo "--- ioreg IOUSB (T2-side; external ports are on the Intel side) ---"
  ioreg -p IOUSB -l -w0 2>/dev/null | grep -iE 'USB (Product|Vendor|Serial)|Mass Storage|IOUSBHostDevice|BSD Name' | head -80 || true
}

set_policy() {
  echo "=== Applying documented pair; UefiPolicy reset to %02 ==="
  nvram -m "$G_SEC:AppleSecureBootUefiPolicy=%02"
  nvram -m "$G_SEC:AppleSecureBootPolicy=%00"
  nvram -m "$G_START:StartupManagerPolicy=%03"
  nvram -m -s "$G_SEC:AppleSecureBootUefiPolicy=%02"
  nvram -m -s "$G_SEC:AppleSecureBootPolicy=%00"
  nvram -m -s "$G_START:StartupManagerPolicy=%03"
}

probe_mace() {
  find_mace
  if [ -z "$MACE" ]; then
    echo "MacEFIUtil: NOT FOUND in PATH / common paths"
    echo "Search manually: ls -l /usr/bin /usr/sbin /usr/local/bin | grep -i efi"
    return
  fi
  echo "MacEFIUtil: $MACE"
  ls -l "$MACE"
  if command -v strings >/dev/null 2>&1; then
    echo "--- selected strings ---"
    strings "$MACE" 2>/dev/null | grep -iE 'usage|nvram|regen|snapshot|MacEFI|Usage' | head -40 || true
  fi
  echo "--- MacEFIUtil -h ---"
  "$MACE" -h 2>&1 | head -40 || true
  echo "--- MacEFIUtil -V/--help ---"
  "$MACE" --help 2>&1 | head -40 || true
  echo "--- MacEFIUtil -v read-only probes (GUID-qualified names) ---"
  for n in \
    "$G_SEC:AppleSecureBootPolicy" \
    "$G_SEC:AppleSecureBootUefiPolicy" \
    "$G_START:StartupManagerPolicy"; do
    echo "--- $n"
    "$MACE" -v "$n" 2>&1 || true
  done
  echo "--- related NVRAM runtime files ---"
  ls -l /var/db/NVRAM_SETTINGS.plist /var/MobileSoftwareUpdate/x86nvram.plist 2>&1 || true
}

case "$MODE" in
  probe)
    echo "=== T2 root probe $(date) ==="
    uname -a
    backup_snapshot
    probe_mace
    probe_usb
    show_policy
    ;;
  apply)
    backup_snapshot
    set_policy
    show_policy
    ;;
  regen)
    echo "REFUSING regen: MacEFIUtil v0.2.9 -r is 'Restoring NVRAM file'" >&2
    echo "(restoreNVRAMFromFile), not snapshot regeneration. Do not delete" >&2
    echo "NVRAM_NEW.snapshot or run -r/-c blindly; inspect MacEFIUtil -h/-v first." >&2
    echo "See docs/07-macefiutil.md." >&2
    exit 2
    ;;
  *)
    echo "usage: $0 [probe|apply]" >&2
    exit 2
    ;;
esac
