#!/usr/bin/env bash
# Run ON THE T2 over palera1n root SSH (port 44): inspect TDM-related NVRAM state
# after the failed cold-boot / T-key experiments. Read-only.
set -u

G_NVRAM="7c436110-ab2a-4bbb-a880-fe41995c9f82"
G_SYS="40a0ddd2-77f8-4392-b4a3-1e7304206516"
G_START="5eeb160f-45fb-4ce9-b4e3-610359abf6f8"
G_SEC="94b73556-2197-4702-82a8-3e1337dafbfb"

echo "=== uname / uptime"
uname -a
uptime 2>&1 || true

echo "=== T2 own nvram (bare, no -m)"
/usr/sbin/nvram enter-tdm-mode 2>&1 || true
/usr/sbin/nvram -p 2>/dev/null | grep -iE 'tdm|target|boot-args|auto-boot' | head -30 || true

echo "=== Mac NVRAM store via nvram -m"
for name in "$G_NVRAM:enter-tdm-mode" "$G_SYS:enter-tdm-mode" \
            "$G_START:StartupManagerPolicy" "$G_SEC:AppleSecureBootPolicy" \
            "$G_NVRAM:efi-boot-device" "$G_NVRAM:efi-boot-device-data"; do
  echo "--- $name"
  /usr/sbin/nvram -m -x "$name" 2>&1 || true
done

echo "=== MacEFIUtil -v"
for name in "$G_NVRAM:enter-tdm-mode" "$G_SYS:enter-tdm-mode" \
            "$G_START:StartupManagerPolicy" "$G_SEC:AppleSecureBootPolicy"; do
  /usr/bin/MacEFIUtil -v "$name" 2>&1 || true
done

echo "=== MacEFIManager ioreg keys"
ioreg -p IOService -r -c MacEFIManager -l -w0 2>/dev/null | \
  grep -oE '"(AppleSecureBootPolicy|[^"]*(tdm|target|StartupManager|Boot|boot)[^"]*)"[^,}]*' | head -80 || true

echo "=== ioreg NVRAM stats for tdm/target/boot"
ioreg -l -w0 2>/dev/null | grep -oE '"[0-9]+:[^"]*(tdm|target|boot)[^"]*"=\{[^}]*\}' | head -80 || true

echo "=== available TDM-related strings/binaries in rootfs"
ls /usr/libexec 2>/dev/null | grep -iE 'tdm|target|disk|efi|boot|mac' | head -80 || true
ls /usr/bin 2>/dev/null | grep -iE 'tdm|target|disk|efi|boot|mac|nvram' | head -80 || true

echo "=== Mac NVRAM variable names containing tdm/target (if nvram -m -p works)"
/usr/sbin/nvram -m -p 2>/dev/null | grep -iE 'tdm|target|disk|boot-device|StartupManager|SecureBoot' | head -80 || true

echo "=== done"
