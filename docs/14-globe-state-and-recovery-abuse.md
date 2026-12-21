# 14 — Globe screen after boot-target injection, and recovery-image abuse plan

Date: 2026-12-21 ~23:20–23:50. MacBook Air 2020 (`MacBookAir9,1`, A2179, T2 `iBridge2,15`), BridgeOS 11.0 / 24P6005.

## What happened in the boot-target experiment

1. With T2 root (palera1n from DFU), both `efi-boot-next` and `efi-boot-device` were written in the Mac NVRAM store (`7C436110-AB2A-4BBB-A880-FE41995C9F82`) to an XML SlingShot boot target for the offline installer USB:
   - `IOPropertyMatch UUID` = USB partition UUID `0A043F54-E3A1-4124-ABB4-F5272F0DE328`
   - `Path` = `\System\Library\CoreServices\boot.efi`
   - Stored as XML bytes ending in NUL (`nvram -m "VAR=<xml>%00"`; `%00` is interpreted as a NUL byte by `nvram`).
2. The NVRAM snapshot verified both variables byte-for-byte; the Mac was rebooted normally from T2 root.
3. The screen stayed **black** after the reboot. Both `efi-boot-next` and `efi-boot-device` were still present after the next DFU root, so the firmware had not consumed/recognized them as a boot target.
4. After re-rooting the T2 from DFU at 23:37, the Mac later showed the **globe / Internet Recovery network picker** (not the full RecoveryOS Utilities screen). The router had no Mac Wi-Fi station/lease active at the check, so no recovery download was in progress.
5. `MacEFIManager` ioreg state changed from the earlier baseline (`X86BootState=0`, `X86SecBootState=0`) to:
   - `X86OSBooted=0`
   - `X86BootState=6`
   - `X86SecBootState=255`
   This indicates the Intel host attempted its boot path and fell into the SlingShot Internet Recovery fallback instead of sitting black. The boot target was not accepted as a bootable OS.

## Why the globe appeared

- T2 root/palera1n re-boots the T2 and lets the Intel host continue its normal UEFI boot path.
- With no usable boot target (our `efi-boot-device`/`efi-boot-next` XML either did not match the USB media or was not honored), the Intel firmware falls back to its built-in SlingShot Internet Recovery globe.
- The earlier `recovery-boot-mode=unused` injection was confirmed consumed (absent from NVRAM after reboot), so it was not the cause of the later globe.

## T2 root vs Internet Recovery disk writes

- T2 root does **not** give access to the internal 256 GB SSD. That disk is attached to the host-visible ANS2 controller (`106b:2005`), separate from the embedded BridgeOS controller (`106b:2002`).
- The globe state is pre-boot firmware UI; it has no shell/root and is not writing the SSD. RecoveryOS only gets SSD access after the BaseSystem image downloads and boots on the Intel host.
- Therefore T2 root cannot intercept the Internet Recovery downloader's disk I/O or write the SSD directly. T2 root can only manipulate BridgeOS, NVRAM, eSPI/ME snapshots (patched `MacEFIUtil`), and T2-side devices.

## Useful abuse surface from the globe state

1. **Full control of the recovery network path.** Internet Recovery contacts `osrecovery.apple.com` (POST `/InstallationPayload/RecoveryImage`) and `oscdn.apple.com` (GET `BaseSystem.chunklist` and `BaseSystem.dmg`) using plain HTTP; DNS overrides on the router and a LAN HTTP server can supply arbitrary responses. This was already used to serve Apple's genuine cached image and chunklist.
   - **Untested high-value test:** with `AppleSecureBootPolicy=%00` (already set on this unit), serve a *modified/unsigned* chunklist + small BaseSystem image and observe whether the pre-boot downloader rejects it on signature (expected if Apple-signed chunklist enforcement is independent of policy) or accepts/downloads it (would open a path to a custom Intel-side RecoveryOS with direct SSD access).
   - Chunklist format observed: `CNKL` magic, 36-byte header (header size 36 at +4, version at +8, chunk count at +12, entry size 36 at +20, total header+entries size at +28), 36-byte entries `[uint32 LE chunk length][SHA-256 32 bytes]`, 256-byte trailing signature block.
2. **NVRAM boot-target correction while T2 root is live:** retry with USB *volume* UUID `263E2C9A-B47D-33D6-BE5C-C074DF5C9788`, try a binary `efi-boot-device-data`, or clear the stale `efi-boot-next`/`efi-boot-device` and test again.
3. **`MacEFIUtil -i` / `allowX86ToBootEv`:** `-i` is blocked by a second x86-state guard ("The x86 is not in shutdown or below. The operation '%c' is not permitted."). The earlier patch bypassed the `-m`/`-q` guard only. Patching this guard could allow `-i` to run eSPI init and `allowX86ToBootEv()`, an untested T2-side boot lever.
4. No known direct root/shell abuse of the globe itself; parser exploitation in SlingShot firmware would be research-grade.

## Test result — unsigned fake recovery image (2026-12-22 00:03)

With the router redirecting both Apple recovery domains to the PC and the Mac connected to `timonpro`, the globe immediately showed `-3002F`.

The local server log showed the Mac repeatedly doing, roughly once per second for at least 13 seconds:

1. `GET /` on `osrecovery.apple.com`
2. `POST /InstallationPayload/RecoveryImage`
3. `GET .../RecoveryImage/BaseSystem.chunklist` (the 328-byte fake unsigned CNKL)

It **never** requested `BaseSystem.dmg` (the 64 KiB fake image). The chunklist response was rejected on every loop, triggering `-3002F` and retries.

Conclusion: the pre-boot Internet Recovery downloader does **not** accept a modified/unsigned chunklist, even with `AppleSecureBootPolicy=%00`. Either the Apple signature block or the chunklist verification metadata is enforced by the pre-boot downloader independently of that NVRAM policy. The simple custom-RecoveryOS-via-fake-image path is closed. (The fake chunklist was crafted from the observed `CNKL` format with a copied invalid 256-byte trailer; a genuinely signed original pair was accepted earlier, so the rejection is consistent with signature enforcement.)

Cleanup after the test: local recovery server and SSH tunnel stopped, router DNS overrides removed, dnsmasq reloaded so Apple domains resolve normally again.

## Current state at end of this chunk

- T2 root SSH on port 44 remains live over NCM (`enp4s0u1i1`, `fe80::cc6b:8cff:fea1:5559`).
- Mac screen: globe / network picker.
- Mac NVRAM: `efi-boot-next` and `efi-boot-device` still point at the USB partition UUID XML; `AppleSecureBootPolicy=%00`, `AppleSecureBootUefiPolicy=%02`, `StartupManagerPolicy=%03`.
- Unsigned fake-image test has been run and rejected (see below); local server/tunnel stopped and router DNS overrides removed.

## Key-leak search (2026-12-22)

Searched English and Russian web results plus GitHub code/repo search for a leaked Apple recovery/BaseSystem chunklist signing key or Apple Secure Boot private key. No credible leak was found:

- Apple's Platform Security Guide states that UEFI firmware verifies the signature of the BaseSystem chunklist before loading it; only Apple's public key is in firmware.
- "Apple Secure Boot private key leak" hits are mostly the 2024 GoFetch side-channel (M-series memory-encryption keys, not an offline Apple signing key and not this T2/Intel Mac), the 2018 iBoot source leak (source code, not signing keys), or Microsoft Secure Boot key leaks (different vendor).
- GitHub hits for `BaseSystem.chunklist`/`CNKL` are chunklist format readers/verifiers and macrecovery download scripts (`t8012/cnklverify`, `MCJack123` CNKL gist, `macrecovery.py` checks the chunklist digital signature); none contain an Apple private key.
- Russian searches likewise returned no report of an Apple recovery/BootROM signing-key leak.

Conclusion: no known offline leak of the Apple key that could re-sign a modified chunklist; the simple signature-reuse path is not viable.

## USB boot-target tests (2026-12-22)

After re-rooting via DFU, the explicit `efi-boot-device` boot-target path was tested with the USB installer physically present:

- Partition-UUID XML target (no `BLLastBSDName`): reboot fell back to SlingShot globe.
- Volume-UUID XML target (`263E2C9A-B47D-33D6-BE5C-C074DF5C9788`): reboot fell back to globe.
- Exact Apple `bless`-style XML (`BLLastBSDName=disk2s2`, partition UUID `0A043F54-E3A1-4124-ABB4-F5272F0DE328`, `\System\Library\CoreServices\boot.efi`), with `efi-boot-next`/`efi-boot-next-data` deleted: reboot fell back to globe.
- Same Apple-format XML plus `AppleSecureBootUefiPolicy=%00`: reboot still fell back to globe.

Conclusion: Intel SlingShot firmware did not honor the XML `efi-boot-device` target (or the USB installer was not visible on the Intel side). Next candidates: binary `efi-boot-device-data` (requires USB GPT start/size and controller path), or patching the second `MacEFIUtil` guard and testing `MacEFIUtil -i` / `allowX86ToBootEv()`. Physical check also required: USB stick power LED/adapter orientation and whether a genuine USB-C-to-USB-A adapter is in use.
