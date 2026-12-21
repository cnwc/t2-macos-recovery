# 10 — T2 root capability inventory and MacEFIUtil guard bypass

Date: 2026-12-21. Device: MacBook Air 2020 (A2179, MacBookAir9,1), T2 iBridge2,15,
BridgeOS 11.0 (24P6005), rooted through palera1n v2.4 / checkm8 / PongoOS.

## What T2 root actually is

Root SSH on port 44 is a BridgeOS (ARM64 T8012) kernel shell, not an Intel-host shell.
It provides:

- root on the writable BridgeOS data volumes (`/private/var`, `/private/preboot`,
  `/private/var/hardware`, `/private/xarts`, `/private/var/MobileSoftwareUpdate`);
  `/` itself is a sealed read-only volume
- Mac/Intel NVRAM access through `/usr/sbin/nvram -m` and `/usr/bin/MacEFIUtil`
- IOKit views of ANS2/SEP/BCE/NOR/USB-VHCI services
- outbound networking back to the PC over the T2 NCM USB link

It does **not** provide access to the main 256 GB macOS SSD. The SSD has two
different interfaces by design:

- host-visible ANS2 (`106b:2005`) on the Intel PCIe side
- BridgeOS internal NVMe (`106b:2002`) with only embedded namespaces:
  - `NS_01` -> `disk0` (2 GB BridgeOS APFS)
  - `NS_02` -> panic-log namespace, no block device
  - `NS_03` -> `disk2` (17 MB) / `disk3` (10 MB binpack)

`macintog/t2-platform-research` confirms the two interfaces are separate and that
namespace type/ID semantics differ. A custom BridgeOS driver written for T2 root
would only see the embedded namespaces, not the host macOS data namespace.

## Root-visible IOKit services

- `AppleANS2NVMeController`, `AppleANS2OOB`
- `AppleSEPManager`, `AppleSEPXARTService`, `AppleMesaSEPDriver`
- `AppleEmbeddedSimpleSPINORFlasherDriver` (`AppleEmbeddedSimpleSPINORFlasherDriverUC`)
- `AppleBCENORFlashDeviceEP`
- `AppleUSBDeviceMux`, `AppleUSBDeviceNCMControl/Data`
- `AppleUSBVHCI...` / BCE virtual USB ports

There is no `AppleNVMePassThrough` kext loaded in BridgeOS.

## MacEFIUtil guards and bypass

The production MacEFIUtil binary refuses privileged operations through two
software checks in `main`:

- dev-fused check: `-w` (writeVar) and related operations
  -> `This unit is not dev-fused. The operation '%c' is not permitted.`
- x86-state check: some operations require the Intel x86 to be in shutdown or below
  -> `The x86 is not in shutdown or below. The operation '%c' is not permitted.`

The binary was copied to the PC and patched offline:

| VMA | original | patched | effect |
|---|---|---|---|
| `0x1000019d0` | `b.hi 0x1000019f0` (`08 01 00 54`) | `b 0x1000019f0` (`08 00 00 14`) | skip x86-state refusal |
| `0x100001a48` | `tbz w8,#0,0x100001a90` (`48 02 00 36`) | `nop` (`1f 20 03 d5`) | skip dev-fused refusal |

Patched binary uploaded to `/private/var/tmp/g6mac/MacEFIUtil.patched`.

Observed after patching on production (non-dev-fused) hardware:

- `-w` accepted (previously refused)
- `-m` prints `Saving ME file(s)` and creates `/private/var/db/IntelME.snapshot`
  (290,844 bytes, starts with `eism` / contains `IFWI`)
- `-a` prints `Saving eSPI snapshot`
- `-n` rewrites `/private/var/db/NVRAM_NEW.snapshot`
- `-v` reads variables still work

Hidden single-letter options recovered from disassembly:
`a` save eSPI snapshot, `c` clear NVRAM, `d` delete variable, `i` init eSPI,
`l` plist handling, `m` save ME, `n` save NVRAM, `q` restore ME,
`r` restore NVRAM, `s` x86Vars plist, `v` readVar, `w` writeVar,
`t` (accepted in getopt but no mapped action in this build).

`MacEFIUtil` also auto-loads NVRAM plist paths when the interface is initialized
(and deletes them after loading), including `/var/db/NVRAM_SETTINGS.plist`,
`/var/MobileSoftwareUpdate/x86nvram.plist`, and `macefi.macosargs`. These paths
are candidates for controlled NVRAM injection/restoration experiments.

## Backups pulled to the PC

`/home/cnw/g6/backups/t2-root-snapshots/`:

- `IntelME.snapshot`
- `NVRAM_NEW.snapshot`
- `restore.log`

The BridgeOS restore log shows normal cleanup/probe noise and repeated recovery
cleanup, but no obvious missing component error beyond expected "not present"
entries.

## Open next steps

1. Inspect the ME/eSPI snapshots and the NVRAM override plist paths.
2. TDM still requires the UEFI/Startup Manager path or a custom firmware/BCE route;
   TDM UTDM (`05ac:1800`) needs a PC-side driver after exposure.
3. Custom PongoOS/kext work is only warranted for pre-boot firmware or host-ANS2
   access; it is not a substitute for the missing host SSD namespace.
