# 01 — Recovery journey

## Machine

- MacBook Air (Retina, 13-inch, 2020), `A2179` / `MacBookAir9,1`, Intel i3.
- Apple T2 Security Chip: `iBridge2,15`, board `J230kAP`, bridgeOS 11.0 (`24P6005` in this session), SecureROM/iBoot `3401.0.0.1.16`.
- State at start: non-booting; only Apple logo → Internet Recovery globe; Internet Recovery ended in `-2003F`.

Personal serials, ECIDs and network identifiers are intentionally excluded.

## 1. Internet Recovery failure

The Mac reached the globe/network picker and started downloading the recovery image, then aborted with `-2003F`.

Packet capture showed DNS and Apple recovery connections worked, but the ~847 MB recovery download ran at roughly 0.6 MB/s and aborted after ~3.5 minutes. Conclusion: the Mac's recovery downloader hit its timeout on the slow Wi-Fi path; the T2 firmware itself was alive.

## 2. T2 DFU revive and restore

Using `idevicerestore` from Linux (see `scripts/mac-recover.sh`):

- Entered T2 DFU: `05ac:1227` (`CPID:8012`, iBoot `3401.0.0.1.16`).
- **Revive** completed (“Restore Finished”, exit 0) without erasing SSD data.
- Later a full **erase/restore** was also completed to reset T2/recovery state.
- Result: T2 firmware healthy, but Internet Recovery still failed at the same download timeout.

DFU is also the entry point for the later palera1n/checkm8 work.

## 3. Local recovery server

To remove the slow internet path, we captured an Apple recovery POST response and served the recovery image from a local machine:

- Router DNS pointed `osrecovery.apple.com` / `oscdn.apple.com` at the router.
- A local HTTP server answered the recovery POST and served `BaseSystem.dmg` / chunklist.
- A reverse tunnel reached the server from the router.

This got the Mac downloading from the LAN, but recoveryOS Wi-Fi power-save still limited it to roughly 0.5–1.1 MB/s and the downloader again stopped around 37–48% with `-2003F`.

Things changed while tuning that path:

- Router Dropbear SSH channel window: 24 KB → 10 MB.
- 5 GHz AP DTIM period: 2 → 1.
- Router SQM shaping was temporarily disabled while downloading large files.

The local server remains in `scripts/local-recovery-server.py` and is documented in [04-local-recovery-server.md](04-local-recovery-server.md).

## 4. Offline macOS 12 USB installer

Because Internet Recovery kept timing out, we built a full offline macOS 12.7.6 installer on Linux with SlickStick from `InstallAssistant.pkg` + `BaseSystem.dmg`:

- GPT: 200 MB EFI System Partition (FAT, empty) + Apple HFS+ `macOS 12 Installer`.
- Recovery system copied; full installer app + `SharedSupport.dmg` streamed (~12 GB).
- Volume verified with `fsck.hfsplus`; `boot.efi` present and HFS+ bless written.
- Build script and checks: [05-usb-installer.md](05-usb-installer.md).

The Mac still ignored/refused external boot under the default T2 Secure Boot policy.

## 5. T2 root through checkm8 / palera1n

See [02-t2-root.md](02-t2-root.md) for the detailed procedure.

- palera1n v2.4 Linux x86_64 static triggered checkm8 on the T2.
- PongoOS appeared as `05ac:4141`; patched BridgeOS kernel booted.
- When the T2 returned as `05ac:8600`, the stock Linux `cdc_ncm` driver failed (`failed to collect endpoints` / `bind() failure`) because the T2 NCM interface has no interrupt endpoint.
- Binary-patched `cdc_ncm_info.flags` in the running kernel module from `0x3830` to `0x3230` (removes `FLAG_LINK_INTR`), then bound the T2 NCM interface.
- SSH became available at `root@<T2 link-local>:44`, password `alpine` (palera1n built-in Dropbear).

T2 details observed: Darwin 25.6.0 / bridgeOS 11.0, `/private/preboot`, `p1ctl`, `palera1nd`, `MacEFIManager`, internal APFS volumes for bridgeOS.

## 6. T2 NVRAM boot policy override

The breakthrough was that root on bridgeOS can read/write the Mac NVRAM store with `nvram -m`.

Original values in the `MacEFIManager.Variables` / NVRAM store:

| GUID | Variable | Before | After |
|---|---|---|---|
| `94B73556-2197-4702-82A8-3E1337DAFBFB` | `AppleSecureBootPolicy` | `02` (Full) | `00` (No Security) |
| `94B73556-2197-4702-82A8-3E1337DAFBFB` | `AppleSecureBootUefiPolicy` | `02` | `00` |
| `5EEB160F-45FB-4CE9-B4E3-610359ABF6F8` | `StartupManagerPolicy` | `00` (External boot off) | `03` (External boot on) |
| `5EEB160F-45FB-4CE9-B4E3-610359ABF6F8` | `StartupManagerManagedPolicy` | `00` | unchanged |

Commands used (on T2, as root):

```sh
nvram -m "94b73556-2197-4702-82a8-3e1337dafbfb:AppleSecureBootPolicy=%00"
nvram -m "94b73556-2197-4702-82a8-3e1337dafbfb:AppleSecureBootUefiPolicy=%00"
nvram -m "5eeb160f-45fb-4ce9-b4e3-610359abf6f8:StartupManagerPolicy=%03"
nvram -m -s "94b73556-2197-4702-82a8-3e1337dafbfb:AppleSecureBootPolicy=%00"
nvram -m -s "94b73556-2197-4702-82a8-3e1337dafbfb:AppleSecureBootUefiPolicy=%00"
nvram -m -s "5eeb160f-45fb-4ce9-b4e3-610359abf6f8:StartupManagerPolicy=%03"
```

Verification:

- `ioreg -p IOService -r -c MacEFIManager -l -w0` showed `AppleSecureBootPolicy = 0`.
- Raw variable entries showed `DataSize=1` and `Data=<00>` / `<03>`.
- Values survived a normal reboot and a later palera1n boot.

Details, caveats and restore commands: [03-nvram-boot-policy.md](03-nvram-boot-policy.md).

## 7. Where it stopped

After the NVRAM changes, the Mac still did not show the Option startup manager; it went Apple logo → Internet Recovery globe. Two USB‑A→USB‑C adapters were tried with the same result.

Open questions recorded in [06-next-steps.md](06-next-steps.md). The leading suspects are:

1. The NVRAM policy not being propagated to the Intel/UEFI boot path. The `t2_efi_unlock` write-up suggests `/var/db/NVRAM_NEW.snapshot` plus `MacEFIUtil -r`, but the exact 11.0 firmware's `MacEFIUtil` v0.2.9 shows `-r` is **restore NVRAM file**, not regeneration (see docs/07); the reset/regeneration mechanism is still unresolved.
2. The Mac not seeing the USB stick/adapter at all; without a bootable volume the startup manager may skip straight to the default Internet Recovery path.
3. Option key timing/state (though the same keyboard is used to enter DFU).
