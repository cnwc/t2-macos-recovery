#!/bin/sh
# Read / apply / restore the T2 Mac NVRAM boot policy from a palera1n-rooted T2.
#
# Run as root ON THE T2 (over SSH port 44), e.g.:
#   sh t2-set-boot-policy.sh read
#   sh t2-set-boot-policy.sh apply
#   sh t2-set-boot-policy.sh restore
#
# NOTE: `nvram -m` is required. Plain `nvram` accesses bridgeOS NVRAM, not the
# Mac NVRAM store used by the Intel boot chain. `nvram -m -s` forces sync.
set -eu

G_SEC="94B73556-2197-4702-82A8-3E1337DAFBFB"
G_START="5EEB160F-45FB-4CE9-B4E3-610359ABF6F8"
NVRAM="${NVRAM:-nvram}"
IOREG="${IOREG:-ioreg}"

if [ "$(id -u)" -ne 0 ]; then
  echo "Run this on the T2 as root." >&2
  exit 1
fi

show() {
  echo "=== Mac NVRAM boot policy values ==="
  "$NVRAM" -m -x "$G_SEC:AppleSecureBootPolicy" 2>&1 || true
  "$NVRAM" -m -x "$G_SEC:AppleSecureBootUefiPolicy" 2>&1 || true
  "$NVRAM" -m -x "$G_START:StartupManagerPolicy" 2>&1 || true
  echo
  echo "=== Raw MacEFIManager entries (DataSize/Data) ==="
  "$IOREG" -p IOService -r -c MacEFIManager -l -w0 2>/dev/null | \
    grep -oE '"94B73556-2197-4702-82A8-3E1337DAFBFB:AppleSecureBoot(Policy|UefiPolicy)"=\{[^}]*\}' || true
  "$IOREG" -p IOService -r -c MacEFIManager -l -w0 2>/dev/null | \
    grep -oE '"5EEB160F-45FB-4CE9-B4E3-610359ABF6F8:StartupManagerPolicy"=\{[^}]*\}' || true
  echo
  "$IOREG" -p IOService -r -c MacEFIManager -l -w0 2>/dev/null | \
    grep -E 'AppleSecureBootPolicy =|RecoveryPolicy' || true
}

write_one() {
  # $1 = GUID:Variable, $2 = %XX byte
  "$NVRAM" -m "$1=$2"
  "$NVRAM" -m -s "$1=$2"
}

apply() {
  echo "Applying known-good pair: No Security secure boot + External Boot ON"
  echo "Leaving/resetting AppleSecureBootUefiPolicy to its observed default %02"
  write_one "$G_SEC:AppleSecureBootUefiPolicy" "%02"
  write_one "$G_SEC:AppleSecureBootPolicy" "%00"
  write_one "$G_START:StartupManagerPolicy" "%03"
  show
}

restore() {
  echo "Restoring observed defaults: Full Security + External Boot OFF"
  write_one "$G_SEC:AppleSecureBootPolicy" "%02"
  write_one "$G_SEC:AppleSecureBootUefiPolicy" "%02"
  write_one "$G_START:StartupManagerPolicy" "%00"
  show
}

backup() {
  OUT="${1:-/private/var/root/nvram-boot-policy-backup.txt}"
  {
    echo "# T2 boot policy backup $(date)"
    for v in \
      "$G_SEC:AppleSecureBootPolicy" \
      "$G_SEC:AppleSecureBootUefiPolicy" \
      "$G_SEC:AppleSecureBootManagedPolicy" \
      "$G_SEC:AppleSecureBootWindowsPolicy" \
      "$G_START:StartupManagerPolicy" \
      "$G_START:StartupManagerManagedPolicy"; do
      echo "--- $v"
      "$NVRAM" -m -x "$v" 2>&1 || true
    done
  } > "$OUT"
  echo "Wrote $OUT"
}

case "${1:-read}" in
  read|show) show ;;
  apply) apply ;;
  restore) restore ;;
  backup) backup "${2:-/private/var/root/nvram-boot-policy-backup.txt}" ;;
  *) echo "usage: $0 [read|apply|restore|backup [file]]" >&2; exit 2 ;;
esac
