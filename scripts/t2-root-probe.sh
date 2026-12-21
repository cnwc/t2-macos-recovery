#!/bin/sh
# Run ON THE T2 over palera1n root SSH (port 44) to probe MacEFIUtil and test
# NVRAM policy / snapshot regeneration on the next session.
#
# Usage:
#   sh t2-root-probe.sh probe    # backup NVRAM, locate MacEFIUtil, show policy
#   sh t2-root-probe.sh apply    # restore documented known-good policy pair
#   sh t2-root-probe.sh regen    # backup, rm NVRAM_NEW.snapshot, MacEFIUtil -r, apply
#
# The regen mode is experimental: it deletes the NVRAM snapshot (resets NVRAM)
# and restores the backup if MacEFIUtil fails. Save a copy first.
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
  echo "--- ioreg USB/storage matches ---"
  ioreg -l -w0 2>/dev/null | grep -iE 'USB (Product|Vendor|Serial)|Mass Storage|BSD Name|SanDisk|External|IOUSBHostDevice' | head -100 || true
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
    backup_snapshot
    find_mace
    if [ -z "$MACE" ]; then
      echo "MacEFIUtil not found; aborting regen (snapshot untouched)." >&2
      exit 1
    fi
    echo "=== Removing $SNAP and running $MACE -r ==="
    rm -f "$SNAP"
    if ! "$MACE" -r; then
      echo "MacEFIUtil -r failed; restoring snapshot backup" >&2
      cp -p "$BACKUP" "$SNAP"
      exit 1
    fi
    set_policy
    show_policy
    if [ -f "$SNAP" ]; then
      cp -p "$SNAP" /private/var/root/NVRAM_NEW.snapshot.after-regen
      ls -l "$SNAP" /private/var/root/NVRAM_NEW.snapshot.after-regen
    else
      echo "WARNING: $SNAP not recreated after MacEFIUtil -r"
    fi
    ;;
  *)
    echo "usage: $0 [probe|apply|regen]" >&2
    exit 2
    ;;
esac
