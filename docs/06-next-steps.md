# 06 — Current status and next steps

End of the 2026-12-20/21 session. The machine is still not booting macOS, but the hard security blockers (T2 firmware, external-boot policy) are well understood and were written from inside a palera1n-rooted T2.

## Confirmed facts

- T2 DFU revive and full restore work from Linux with `idevicerestore`.
- Internet Recovery reaches the download and fails with `-2003F`; the same happens with a local recovery server because the Mac's recoveryOS Wi-Fi downloader is very slow (~0.5–1.1 MB/s) and times out.
- Offline macOS 12.7.6 USB installer built with SlickStick is structurally valid (`fsck.hfsplus`, `boot.efi`, bless, ~12 GB payload).
- checkm8/palera1n v2.4 roots the T2's bridgeOS 11.0; root SSH is reachable on POSIX port 44 with password `alpine` after patching `cdc_ncm` to drop `FLAG_LINK_INTR`.
- `nvram -m` reads/writes the Mac NVRAM store; `AppleSecureBootPolicy=00`, `AppleSecureBootUefiPolicy=00`, `StartupManagerPolicy=03` were written, verified as 1-byte values in `MacEFIManager.Variables`, persisted across reboot, and are present in the pulled `/private/var/db/NVRAM_NEW.snapshot` ($VSS store, 45 entries). Persistence/stale snapshot is ruled out.
- Holding Option after that still produced no startup-manager picker; the Mac went Apple logo → Internet Recovery globe. Two USB‑A→USB‑C adapters were tried; T2 did not see the stick on its own `/dev/disk*`.

## Not yet established / leading hypotheses

1. **Extra policy deviation / MacEFIUtil host interface.**
   `NVRAM_NEW.snapshot` already contains `AppleSecureBootPolicy=00`, `AppleSecureBootUefiPolicy=00`, `StartupManagerPolicy=03`, so a missing write is not the issue. The first thing to test is resetting our inferred `AppleSecureBootUefiPolicy` back to its original `%02` (done automatically by `scripts/t2-set-boot-policy.sh apply`). Firmware extraction of bridgeOS 11.0 `/usr/bin/MacEFIUtil` v0.2.9 shows `-r` is **restore NVRAM file** (`restoreNVRAMFromFile`), not regeneration; do not delete the snapshot or run `-r`/`-c` blindly. The next safe step is the probe's `MacEFIUtil -h` and read-only `-v` results; later consider controlled `-w`/`-v` host-interface experiments using the actual NVRAM variable names. Full map: `docs/07-macefiutil.md`.
2. **USB stick/adapter not visible to the Mac.** If no bootable volume is found, the startup manager may skip the picker and take the default Internet Recovery path. Verify the adapter on another host (USB-C port), try a direct USB-C flash drive/hub, check whether the stick LED/activity appears, and inspect the stick on a Linux host (`lsblk`, mount read-only, `slickstick.py verify`).
3. **Option-key delivery/timing.** Try holding left Option before pressing power and keep holding ~20 s; try the other USB-C port; test an external USB keyboard if available. The same keyboard already works for DFU key combos (Right Shift + Left Option + Left Control).
4. **Alternative boot path.** If startup manager remains inaccessible, explore the T2/Intel NVRAM boot-device path (`efi-boot-device` / `efi-boot-device-data`) or improve the local recovery download path. The local recovery server works; the bottleneck is the Mac's recoveryOS Wi-Fi downloader.

## Live status — 2026-12-21 ~17:00

- Mac in DFU (`05ac:1227`) → palera1n v2.4 succeeded (`Checkmate!`, PongoOS, kernel boot) → T2 USB `05ac:8600`.
- `cdc_ncm.ko.xz` auto-patched at `.rodata` offset `0x57a0` (0x3830 → 0x3230); patched module loaded; T2 NCM interface appeared as `enp4s0u1i1`; root SSH on port 44 worked (`root` / `alpine`).
- `t2-root-probe.sh probe` ran: `/usr/bin/MacEFIUtil` v0.2.9 exists; `dev-fused: no.`; `-v` with GUID-qualified names returned `AppleSecureBootPolicy=%00`, `AppleSecureBootUefiPolicy=%00`, `StartupManagerPolicy=%03`; bare variable names do not work; `efi-boot-device*` absent; T2 IOUSB root only; `/dev/disk0..3` internal only.
- `apply` ran: `AppleSecureBootUefiPolicy` reset to `%02`, while `AppleSecureBootPolicy=%00` and `StartupManagerPolicy=%03` stayed; confirmed via `MacEFIUtil -v` and pulled snapshot (`%00/%02/%03`).
- **Next physical step:** attach the USB installer stick (direct USB-C or known-good adapter), keep charger, force off, hold left Option, press power, keep Option held ~20 s; report picker/globe/black.

## Next session asks

- Reconnect USB, put Mac in DFU (`05ac:1227`), and run palera1n so the T2 is rooted again if needed.
- Bring/verify a known-good USB-C-to-USB-A adapter (or a direct USB-C stick) and the built installer stick.
- Tell any result of Option tries precisely: black/picker screen, globe, or black+reboot.

### Prepared morning sequence

The host launcher automates everything except the physical DFU key combo and the two password prompts (sudo and T2 `alpine`):

```sh
cd /path/to/t2-macos-recovery
sudo true   # enter your sudo password once before running
PALERA1N=/path/to/palera1n ./scripts/t2-next-session.sh probe
```

The launcher logs to `/tmp/t2-next-session.log` (override with `T2_LOG`) and gives palera1n a 120 s timeout (`PALERA1N_TIMEOUT`). If palera1n reports `Checkmate!` but the T2 drops off USB before reconnecting (a timeout waiting for download mode), it exits immediately with a message; keep the charger attached, force off, re-enter DFU, and rerun. That first attempt does not change NVRAM.

Then, once satisfied with `probe`, run `./scripts/t2-next-session.sh apply`, reboot/power-cycle, and test Option. If the picker still does not appear, inspect the probe's `MacEFIUtil -h`/`-v` and USB results before any further NVRAM change. Each run pulls the latest snapshot into `./t2-snapshots/` and parses it.

The remote script modes are:

- `probe`: backs up `NVRAM_NEW.snapshot`, locates `MacEFIUtil` and prints its help/strings, lists the T2's view of disks/USB storage, shows `efi-boot-device*` variables, and shows policy values.
- `apply`: sets the documented pair (`AppleSecureBootPolicy=%00`, `StartupManagerPolicy=%03`) and resets the inferred `AppleSecureBootUefiPolicy` to `%02`.
- `regen`: disabled. The firmware's `MacEFIUtil -r` is restore NVRAM file, not regeneration; the scripts refuse this mode.

If `probe` shows no USB mass-storage device at all from the T2 side, treat it as an adapter/stick visibility problem before changing NVRAM further.

Manual equivalent:

```sh
scp -6 -P 44 scripts/t2-root-probe.sh root@<t2-link-local>:/private/var/root/
ssh -6 -p 44 root@<t2-link-local> 'sh /private/var/root/t2-root-probe.sh probe'
ssh -6 -p 44 root@<t2-link-local> 'sh /private/var/root/t2-root-probe.sh apply'
```

## Exploit research pointers (not yet done)

- Actual `MacEFIUtil` option behavior (`-v`/`-w` host variables, `-n` save NVRAM file, `-r` restore NVRAM file) — see `docs/07-macefiutil.md`.
- `MacEFIManager` IOKit service and `MacEFINvramManager` class; T2 user clients (`MacEFIManagerUserClient`, `AppleFirmwareUpdateUserClient`) and their methods/entitlements.
- `setNVRAMVariable` symbol candidate noted in Burning-iBridge's research but not validated as callable/authorized.
- Setting `efi-boot-device`/`efi-boot-device-data` directly from T2 root to skip the startup manager; requires knowing the USB EFI device path and partition UUID.
- NVRAM snapshot (`/private/var/db/NVRAM_NEW.snapshot`) format and whether it can be rewritten on T2 root; `MacEFI.hash` is a 32-byte hash likely tied to `/private/preboot/.../MacEFI.img4`.
