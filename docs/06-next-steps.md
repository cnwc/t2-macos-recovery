# 06 — Current status and next steps

End of the 2026-12-20/21 session. The machine is still not booting macOS, but the hard security blockers (T2 firmware, external-boot policy) are well understood and were written from inside a palera1n-rooted T2.

## Confirmed facts

- T2 DFU revive and full restore work from Linux with `idevicerestore`.
- Internet Recovery reaches the download and fails with `-2003F`; the same happens with a local recovery server because the Mac's recoveryOS Wi-Fi downloader is very slow (~0.5–1.1 MB/s) and times out.
- Offline macOS 12.7.6 USB installer built with SlickStick is structurally valid (`fsck.hfsplus`, `boot.efi`, bless, ~12 GB payload).
- checkm8/palera1n v2.4 roots the T2's bridgeOS 11.0; root SSH is reachable on POSIX port 44 with password `alpine` after patching `cdc_ncm` to drop `FLAG_LINK_INTR`.
- `nvram -m` reads/writes the Mac NVRAM store; `AppleSecureBootPolicy=00`, `AppleSecureBootUefiPolicy=00`, `StartupManagerPolicy=03` were written, verified as 1-byte values in `MacEFIManager.Variables`, and persisted across reboot.
- Holding Option after that still produced no startup-manager picker; the Mac went Apple logo → Internet Recovery globe. Two USB‑A→USB‑C adapters were tried; T2 did not see the stick on its own `/dev/disk*`.

## Not yet established / leading hypotheses

1. **NVRAM snapshot regeneration required for Intel-side policy.**
   The `t2_efi_unlock` write-up describes deleting `/var/db/NVRAM_NEW.snapshot` and running `MacEFIUtil -r` to regenerate NVRAM on T2. The file exists on this machine (`/private/var/db/NVRAM_NEW.snapshot`, `MacEFI.hash`), but `MacEFIUtil` is not in the ordinary bridgeOS root — it appears in the ramdisk workflow. Research how to obtain/run that helper, or whether `MacEFIManager`/`AppleFirmwareUpdate` services can trigger regeneration with root + palera1n. Until then, the policy writes may be visible to bridgeOS but not consumed by the Intel startup path.
2. **USB stick/adapter not visible to the Mac.** If no bootable volume is found, the startup manager may skip the picker and take the default Internet Recovery path. Verify the adapter on another host (USB-C port), try a direct USB-C flash drive/hub, check whether the stick LED/activity appears, and inspect the stick on a Linux host (`lsblk`, mount read-only, `slickstick.py verify`).
3. **Option-key delivery/timing.** Try holding left Option before pressing power and keep holding ~20 s; try the other USB-C port; test an external USB keyboard if available. The same keyboard already works for DFU key combos (Right Shift + Left Option + Left Control).
4. **Alternative boot path.** If startup manager remains inaccessible, explore the T2/Intel NVRAM boot-device path (`efi-boot-device` / `efi-boot-device-data`) or improve the local recovery download path. The local recovery server works; the bottleneck is the Mac's recoveryOS Wi-Fi downloader.

## Next session asks

- Reconnect USB, put Mac in DFU (`05ac:1227`), and run palera1n so the T2 is rooted again.
- Bring/verify a known-good USB-C-to-USB-A adapter (or a direct USB-C stick) and the built installer stick.
- Tell any result of Option tries precisely: black/picker screen, globe, or black+reboot.

## Exploit research pointers (not yet done)

- `MacEFIUtil -r` / NVRAM regeneration; `MacEFIManager` IOKit service and `MacEFINvramManager` class; T2 user clients (`MacEFIManagerUserClient`, `AppleFirmwareUpdateUserClient`) and their methods/entitlements.
- `setNVRAMVariable` symbol candidate noted in Burning-iBridge's research but not validated as callable/authorized.
- Setting `efi-boot-device`/`efi-boot-device-data` directly from T2 root to skip the startup manager; requires knowing the USB EFI device path and partition UUID.
- NVRAM snapshot (`/private/var/db/NVRAM_NEW.snapshot`) format and whether it can be rewritten on T2 root; `MacEFI.hash` is a 32-byte hash likely tied to `/private/preboot/.../MacEFI.img4`.
