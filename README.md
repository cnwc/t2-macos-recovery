# T2 macOS recovery — MacBook Air 2020

Field notes, scripts and NVRAM findings from recovering a non-booting **MacBook Air (Retina, 13-inch, 2020, A2179 / `MacBookAir9,1`)** with an **Apple T2 Security Chip** (`iBridge2,15`, bridgeOS 11.0 / `24P6005`, SecureROM `iBoot-3401.0.0.1.16`).

The goal was to get a working macOS installation back onto a machine that only booted to the Internet Recovery globe and then failed with `-2003F`.

> These are research notes, not an official Apple procedure. Use on hardware you own. Reading/writing NVRAM boot policy and running checkm8 on the T2 lowers security; see the warnings in each document.

## Status at a glance

| Stage | Result |
|---|---|
| T2 DFU revive / full restore via `idevicerestore` on Linux | ✅ Works; bridgeOS firmware restored |
| Internet Recovery over Wi-Fi | ❌ `-2003F`: BaseSystem download stalls and times out |
| Local recovery server (DNS spoof + reverse tunnel) | ⚠️ Boots into download, but recoveryOS Wi-Fi still times out |
| Offline macOS 12.7.6 USB installer built on Linux (SlickStick) | ✅ Built and verified on Linux |
| T2 root via checkm8 / palera1n v2.4 | ✅ Root SSH on bridgeOS (`05ac:8600` NCM + patched `cdc_ncm`) |
| T2 NVRAM boot policy override (`nvram -m`) | ✅ Written, read back and persisted across reboot |
| Mac booting the USB installer | ❌ Still skipped the Option picker → Apple logo → globe after the changes |
| NVRAM snapshot (`NVRAM_NEW.snapshot`) | ✅ Contains `AppleSecureBootPolicy=00`, `AppleSecureBootUefiPolicy=00`, `StartupManagerPolicy=03`; persistence confirmed |
| USB stick visibility on Mac | ❓ Unconfirmed; T2 itself does not enumerate external USB storage |

**Current blocker (end of 2026-12-21 session):** after setting `AppleSecureBootPolicy=00`, `AppleSecureBootUefiPolicy=00` and `StartupManagerPolicy=03`, holding Option still produced no startup-manager picker and the Mac fell back to the Internet Recovery globe. Two different USB‑A→USB‑C adapters were tried. The snapshot was later parsed and does contain these values, so persistence is confirmed. Firmware inspection also corrected a key assumption: `MacEFIUtil -r` is **restore NVRAM file**, not regeneration. Remaining tests are restoring the inferred `AppleSecureBootUefiPolicy` to `%02`, probing `MacEFIUtil`'s real options/read-only host variables, and verifying whether the Mac firmware enumerates the USB installer at all.

## Documents

- [Recovery journey](docs/01-recovery-journey.md) — DFU, `-2003F`, local recovery server, USB installer, T2 exploit.
- [T2 root with checkm8 / palera1n](docs/02-t2-root.md) — DFU entry, NCM binding, `cdc_ncm` patch, SSH on port 44.
- [NVRAM boot policy](docs/03-nvram-boot-policy.md) — exact GUIDs, values, commands, verification and restore.
- [Local recovery server](docs/04-local-recovery-server.md) — how the Apple recovery endpoint spoof works.
- [Offline installer USB](docs/05-usb-installer.md) — SlickStick build, layout, bless, checks.
- [Current status and next steps](docs/06-next-steps.md) — what is known, what is not, what to test next.
- [`MacEFIUtil` findings](docs/07-macefiutil.md) — actual v0.2.9 options and why `-r` is not a regeneration flag.

## Scripts

- [`scripts/mac-recover.sh`](scripts/mac-recover.sh) — T2 DFU revive / full restore with `idevicerestore`.
- [`scripts/t2-set-boot-policy.sh`](scripts/t2-set-boot-policy.sh) — run on the T2 to read, apply or restore the NVRAM boot policy.
- [`scripts/parse-t2-nvram-snapshot.py`](scripts/parse-t2-nvram-snapshot.py) — parse a pulled `NVRAM_NEW.snapshot` ($VSS store) and inspect policy bytes.
- [`scripts/patch-cdc-ncm.py`](scripts/patch-cdc-ncm.py) — patch `cdc_ncm.ko` flags so Linux binds the T2 NCM interface.
- [`scripts/t2-link.sh`](scripts/t2-link.sh) — create a stable IPv6 link-local NetworkManager profile for the T2 USB link.
- [`scripts/t2-root-probe.sh`](scripts/t2-root-probe.sh) — run on the T2 next session: probe `MacEFIUtil` (help/strings/read-only probes), USB visibility and policy; apply the known-good NVRAM pair. `regen` is disabled.
- [`scripts/t2-next-session.sh`](scripts/t2-next-session.sh) — host launcher: waits for DFU, runs palera1n, fixes `cdc_ncm`, pushes/runs the probe script over SSH, pulls the snapshot.
- [`scripts/build-macos-usb.sh`](scripts/build-macos-usb.sh) — build a macOS 12 offline installer with SlickStick on Linux.
- [`scripts/local-recovery-server.py`](scripts/local-recovery-server.py) — sanitized local spoof of Apple's Internet Recovery endpoints.

## What is not in this repo

- No SSH keys, tokens, Apple session cookies, LLM API keys, router backups, disk images, partition dumps or packet captures.
- No device serial numbers, ECIDs, Wi-Fi details or MAC addresses.
- The palera1n binary is not committed; download it from the palera1n project (this session used v2.4, SHA-256 `ea531df933c0c8edab25ecb8f43faedd010177484482bb3744eaa4cf1cd48658`).
- The prebuilt `cdc_ncm` module is not committed because it is kernel-version-specific; use the patch script against your running kernel's module.

## Credits

See [CREDITS.md](CREDITS.md). This work stands on palera1n/checkm8/pongoOS, SlickStick, OpenCore Legacy Patcher, Apple's Platform Security docs and reverse-engineering write-ups by the community.
