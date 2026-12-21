# 05 — Offline macOS 12 installer USB

## Build on Linux

SlickStick can turn `BaseSystem.dmg` + `InstallAssistant.pkg` into a bootable HFS+ installer without a Mac. The build here used **macOS 12.7.6** (last macOS supporting the 2020 Intel MacBook Air family; macOS 26/Tahoe dropped Intel).

```sh
./scripts/build-macos-usb.sh /dev/sdX \
  /path/to/BaseSystem.dmg \
  /path/to/InstallAssistant.pkg \
  "macOS 12 Installer"
```

The script calls SlickStick's `build --arch intel --strategy stream` flow. You need a checkout of SlickStick (`SLICKSTICK_REPO`) and a `bsdtar` wrapper that understands the XAR members inside `InstallAssistant.pkg` if your Nix `bsdtar` lacks XAR support. SlickStick dependencies: `python3 gptfdisk hfsprogs libarchive dosfstools util-linux curl git p7zip parted xar`.

## Resulting layout

```text
/dev/sdX
├─ sdX1  200 MiB  EFI System Partition  FAT (empty; vestigial for Intel boot)
└─ sdX2  57 GiB   Apple HFS+           label: macOS 12 Installer
```

Build verification observed in the log:

- HFS+ volume verified with `fsck.hfsplus`.
- `System/Library/CoreServices/boot.efi` present.
- HFS+ bless written (`folder=3832 file=44420`) as “T2 insurance”.
- `.IAPhysicalMedia` + synthesized root markers/icon; recovery system + Install app + `SharedSupport.dmg` streamed (~12 GB).

SlickStick's own `verify` command checks `boot.efi`, Intel boot layout and the markers. The upstream Intel documentation notes that HFS+ bless is **not required on pre-T2 Intel**, but T2 untested in upstream, so the build writes the bless anyway. Intel Macs boot a USB installer from the HFS+ volume's blessed `boot.efi`; the empty ESP is not normally where the Intel firmware boots from.

## Boot check on the Mac

1. Plug the stick into the Mac via a known-good adapter (USB‑C male → USB‑A female; not the reverse direction).
2. Fully shut down.
3. Hold **left Option first**, press power once while still holding Option, and keep holding ~20 s.
4. A dark startup-manager screen should appear; select the USB installer.

If no picker appears and the Mac jumps to the globe, check the adapter on a PC USB-C port (or another Mac/USB-C stick) and try the other Mac USB-C port. Also verify the stick appears as a USB mass-storage device before blaming the firmware.

## Status in this session

- Stick built and verified on Linux.
- T2 Secure Boot originally blocked external boot (`AppleSecureBootPolicy=02`, `StartupManagerPolicy=00`).
- After setting No Security + External Boot On (`03`) via T2 root, holding Option **still skipped the picker** and fell back to Internet Recovery with two adapters tried.
- The stick was not visible in T2's own disk list; this may be normal (external USB ports on the Intel side) or may indicate the adapter/stick is not reaching the Mac at all.
- 2026-12-21 afternoon: T2 root probe ran; `MacEFIUtil -v` (GUID-qualified names) confirmed `AppleSecureBootPolicy=%00`, `StartupManagerPolicy=%03`; `apply` reset the inferred `AppleSecureBootUefiPolicy` to `%02` and it was verified in `MacEFIUtil -v` and the pulled snapshot. Next test is a real Option-key boot with the stick attached (see `docs/06`).
