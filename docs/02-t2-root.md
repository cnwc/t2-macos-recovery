# 02 — T2 root with checkm8 / palera1n

> Tethered/per-boot exploit only. It does **not** boot Linux, does not unlock the Mac and does not survive a normal reboot. Root SSH only exists while palera1n's patched bridgeOS kernel is running. The T2's own secure boot (“Secure boot the T2 chip”) is still in effect; the NVRAM policy changes in this repo apply to the Intel-side boot chain.

## Prerequisites

- Linux host with USB access (`sudo` required for USB and module reload).
- MacBook Air 2020 (T2) with USB-C cable.
- palera1n v2.4 Linux x86_64 static (SHA-256 of the binary used here: `ea531df933c0c8edab25ecb8f43faedd010177484482bb3744eaa4cf1cd48658`).
- The Python patch script in `scripts/patch-cdc-ncm.py`.

## 1. Enter DFU

With the Mac off and the USB-C data cable connected to the Linux host:

1. Hold **Power** ~10 s to force off, wait ~5 s.
2. Hold **Power**, immediately add **Right Shift + Left Option + Left Control**, hold all four ~3 s, release.

Check Linux sees `05ac:1227` (Apple Mobile Device DFU Mode). The `scripts/mac-recover.sh` script waits for this too.

## 2. Run palera1n

```sh
sudo ./palera1n -f -v
```

Expected sequence:

1. Checkm8 succeeds (`Checkmate!`).
2. Device re-enumerates as `05ac:1227` (DFU confirm), then `05ac:4141` (PongoOS).
3. PongoOS uploads the patched BridgeOS kernel; after about a minute the device returns as **`05ac:8600` Apple T2 Controller** with an NCM interface.

## 3. Fix `cdc_ncm` binding on Linux

Problem: the T2's NCM USB interface (`05ac:8600`) has **no interrupt/status endpoint**. The stock `cdc_ncm` driver's `FLAG_LINK_INTR` makes `cdc_ncm_bind_common` reject it with “failed to collect endpoints”, so no `usb0`/`enp...` interface appears.

Fix: clear the `FLAG_LINK_INTR` bit in `cdc_ncm_info.flags`:

- Stock flags value: `0x3830`
- Patched flags value: `0x3230`
- Byte change in uncompressed `cdc_ncm.ko`: `30 38 00 00` → `30 32 00 00` (32-bit flags value 0x3830 → 0x3230).
- The file offset **moves between kernel builds**: in the 7.3.5-zen1 build used on 2026-12-21 the pattern is in `.rodata` at `0x57a0` (earlier notes saying 0x5658/0x5659 were wrong). The script now auto-locates the single pattern in ELF `.rodata` and only uses `--offset` when explicitly given.

Run the patch script (unprivileged; it only reads the module and writes /tmp), then reload the module as root:

```sh
python3 scripts/patch-cdc-ncm.py \
  --module /run/booted-system/kernel-modules/lib/modules/$(uname -r)/kernel/drivers/net/usb/cdc_ncm.ko.xz \
  --out /tmp/cdc_ncm_patched.ko
sudo rmmod cdc_mbim cdc_wdm cdc_ncm 2>/dev/null || true
sudo insmod /tmp/cdc_ncm_patched.ko
```

The script decompresses `.ko.xz` if needed, validates the original byte/pattern and writes the patched uncompressed module. It refuses to patch if the expected pattern is not found; override with `--offset` only after checking a different build manually.

Journal should then show:

```
usb 3-1: Product: Apple T2 Controller
cdc_ncm 3-1:1.1: MAC-Address: ...
cdc_ncm 3-1:1.1 usb0: register 'cdc_ncm'
cdc_ncm 3-1:1.1 enp...: renamed from usb0
```

The module rename depends on udev/NetworkManager naming; find the interface with `ip -br link`.

## 4. Reach SSH on the T2

1. The T2 gives itself an IPv6 link-local address derived from its NCM MAC.
2. Linux needs an IPv6 link-local on the NCM interface too. The host NetworkManager may grab the interface, try DHCP, fail and remove the address. Create a manual link-local profile without sudo (polkit permitting):

```sh
./scripts/t2-link.sh <interface>
```

or manually:

```sh
nmcli connection add type ethernet ifname <iface> con-name t2-link \
  ipv4.method disabled ipv6.method link-local
nmcli device set <iface> managed yes
nmcli connection up t2-link ifname <iface>
```

3. Find the T2's link-local (e.g. `ping -6 -c1 ff02::1%<iface>` or inspect neighbor discovery).
4. SSH:

```sh
ssh -6 -p 44 root@<t2-link-local-with-%iface>
```

The palera1n built-in Dropbear accepts **root / `alpine`** on port **44** on all interfaces. The host key is regenerated per boot; use `StrictHostKeyChecking=accept-new` rather than disabling checks globally.

## 5. Useful checks on the T2

```sh
id                       # uid=0(root)
uname -a                 # Darwin ... RELEASE_ARM64_T8010, iBridge2,15
cat /System/Library/CoreServices/SystemVersion.plist
ioreg -p IOService -r -c MacEFIManager -l -w0
nvram -m -x "94B73556-2197-4702-82A8-3E1337DAFBFB:AppleSecureBootPolicy"
ioreg -l -w0 | grep -i nvram
```

Important paths/daemons seen on this machine:

- `/private/preboot/<hash>` — bridgeOS preboot and firmware (`MacEFI.img4`, kernelcache, etc.).
- `/private/var/db/NVRAM_NEW.snapshot` and `MacEFI.hash`.
- `/cores/binpack/usr/sbin/p1ctl`, `/usr/sbin/nvram`.
- `/System/Library/PrivateFrameworks/MobileStorage.framework`, `BridgeXPC.framework`.
- `MacEFIManager` IOKit service with a `Variables` dictionary containing the Mac EFI/NVRAM variables.

## 6. Exit / cleanup

- Sending `reboot` or power-cycling ends the palera1n session; the next normal boot runs stock bridgeOS with no SSH.
- If SSH stops working after a reconnect, re-run palera1n (DFU required).
- Do not expose port 44 or the `alpine` default password to an untrusted network; this is a local-cable lab setup only.
