# 13 — Next logical approaches after stopping RecoveryOS retries

Date: 2026-12-21. MacBook Air 2020 (`MacBookAir9,1`, A2179, T2 `iBridge2,15`), currently in DFU (`05ac:1227`), BridgeOS 11.0/24P6005.

## What we know and what is blocked

- checkm8/palera1n gives repeatable BridgeOS/T2 root from DFU, and Mac NVRAM access via `nvram -m` or patched `MacEFIUtil`.
- The internal 256 GB SSD is on the host-visible ANS2 controller (`106b:2005`), not the embedded controller (`106b:2002`) BridgeOS root can see. T2 root alone cannot read/write the macOS data namespace.
- Internet Recovery through our router AP failed repeatedly at the Mac-side downloader (888 MB: ~78% and ~58%; 653 MB signed fallback: ~87.7% / 573.5 MB then BrokenPipe + `-3002F`). Server pacing, no-`Content-Length`, and image-size changes did not prevent the Mac-side stall.
- Startup keys (Option, Command-R, T) are ignored by the Intel startup path; TDM never exposed `05ac:1800`; the USB installer was not seen in the startup picker; DFU restore only restores BridgeOS/T2 firmware.

## Ways to access the internal SSD

1. **Boot any host OS that has the NVMe driver** — RecoveryOS, macOS installer, or Linux on the Intel side. Once booted, the SSD is an ordinary NVMe disk for `diskutil`, `asr`, `bless`, or Linux tools. This is the practical route; the problem is only getting a host environment to boot.
2. **Target Disk Mode (UTDM `05ac:1800`)** — would export the SSD to the PC over USB-C/Thunderbolt. Needs a working TDM trigger and a USB3/Thunderbolt-capable cable/port. Earlier NVRAM attempts (`enter-tdm-mode` in T2-own and Mac store, `%01` and `true`) did not engage it; the untried piece is direct MacEFIUtil `-w` / preloaded NVRAM injection and checking whether the T2 or Intel startup path consumes it.
3. **T2 ANS2 out-of-band (`AppleANS2OOB`) / custom BridgeOS driver** — research-grade. `AppleANS2OOB` appears in the BridgeOS IOKit tree, but no public tool or documented protocol for reaching host namespaces; would require firmware reverse engineering and a custom PongoOS/BridgeOS module. Not a quick path.
4. **Hardware** — the SSD is soldered; board-level repair/replacement or Apple service, not a software route.
5. **DFU restore / Apple Configurator** — only BridgeOS/T2 firmware, not a macOS install.

## Injecting into regular/Intel boot instead of Internet Recovery

The realistic lever with T2 root is **Mac NVRAM and preboot influence**, not writing the host disk directly:

- **Mac NVRAM boot variables**: `efi-boot-device`, `efi-boot-device-data`, `efi-boot-next` (the UEFI equivalent of `bless --setBoot`). If we can provide a valid UEFI device path for the USB installer or a network boot target, the firmware may boot it without the startup picker. These variables are currently absent.
- **MacEFIUtil preloaded NVRAM hooks**: MacEFIUtil auto-loads plists such as `/var/db/NVRAM_SETTINGS.plist`, `/var/MobileSoftwareUpdate/x86nvram.plist`, and `macefi.macosargs` during initialization, then deletes them. Writing one of these from BridgeOS root could inject Mac NVRAM settings on a normal boot without another manual `nvram` call. Worth testing with a harmless variable first, then with boot-device/verbose boot args.
- **Direct `MacEFIUtil -w`** (patched guard bypass) has not yet been tested for boot-policy/TDM variables; earlier tests used `nvram -m`. This is the clean next experiment if we go back into DFU root.
- **USB installer note**: external USB ports are on the Intel side, so T2 root's IOReg only seeing a USB Root does not prove the stick was invisible to Intel UEFI. The startup picker may simply be bypassed/broken; a valid `efi-boot-device` path is the test. Use a direct USB-C flash drive or a known-good USB-C-to-A adapter in the correct orientation.
- **Custom PongoOS/MacEFI patch**: checkm8 can load unsigned code on T2, but boot firmware is Image4-signed and there is no ready public MacOS-installer path; modifying firmware risks bricking/losing recovery. Research-grade last resort.
- **RecoveryOS transport change (not firmware injection)**: the 653 MB run got to 87.7%, so a wired USB-C Ethernet adapter for the Mac or a dedicated AP (like the reference A2179 setup) is still the lowest-risk way to let the host RecoveryOS finish. No tool modification needed.

## Recommended order

1. **If hardware is available:** try RecoveryOS again over USB-C Ethernet or a dedicated AP/hotspot; the previous failures are Wi-Fi/downloader stalls, and the smaller signed image already reached 87.7%. This avoids another DFU cycle.
2. **If no hardware:** re-enter palera1n T2 root and run the NVRAM/boot-injection experiments: first verify MacEFIUtil preload hook with a harmless variable, then try `MacEFIUtil -w` and `efi-boot-device`/TDM values; test whether a direct USB-C installer is actually seen by Intel UEFI.
3. **Research branch only:** inspect `AppleANS2OOB`/firmware for host-namespace access or build a PongoOS module; no public known solution and high risk. Do not modify BaseSystem/chunklist for normal Recovery (signed chunklist rejects it).

## What not to repeat

- No more HTTP server pacing/Content-Length tweaks on the same router AP; the Mac-side stall happened at 58%, 78%, and 87.7% across configurations.
- No more blind Option-key/TDM key tries without a specific NVRAM/transport change. TDM only makes sense with a USB3/Thunderbolt cable and verified UTDM enumeration (`05ac:1800`).
- Do not patch the signed recovery image and expect normal Recovery to accept it; any verifier bypass needs a custom boot/PongoOS flow first.
