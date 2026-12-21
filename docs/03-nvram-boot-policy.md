# 03 — T2 NVRAM boot policy

This is the key finding: with root on bridgeOS, `nvram -m` can read and write the **Mac NVRAM store** used by the Intel boot chain. The `nvram` utility without `-m` talks to bridgeOS's own NVRAM, which is a different set of variables.

## What the variables mean

| GUID | Variable | Observed before | Set to | Meaning / source |
|---|---|---|---|---|
| `94B73556-2197-4702-82A8-3E1337DAFBFB` | `AppleSecureBootPolicy` | `%02` | `%00` | Secure Boot: `00` No Security, `01` Medium, `02` Full. OCLP `check_ap_security_policy()`, Apple `AppleImg4Verification.h`, 5T33Z0 command reference. |
| `94B73556-2197-4702-82A8-3E1337DAFBFB` | `AppleSecureBootUefiPolicy` | `%02` | `%00` | Also observed `%02` before; set to `%00` as the UEFI-side policy. Not mentioned in the main `t2_efi_unlock` write-up; this one is an inference. |
| `5EEB160F-45FB-4CE9-B4E3-610359ABF6F8` | `StartupManagerPolicy` | `%00` | `%03` | External boot policy. munkireport's T2 check treats `%03` as `EXTERNALBOOT_ON` and `%00` as `EXTERNALBOOT_OFF`. |
| `5EEB160F-45FB-4CE9-B4E3-610359ABF6F8` | `StartupManagerManagedPolicy` | `%00` | unchanged | Managed/MDM override; leave alone. |
| `94B73556-2197-4702-82A8-3E1337DAFBFB` | `AppleSecureBootManagedPolicy` | `%00` | unchanged | Leave alone. |
| `94B73556-2197-4702-82A8-3E1337DAFBFB` | `AppleSecureBootWindowsPolicy` / `AppleSecureBootWindowsManagedPolicy` | `%00` | unchanged | Already zero. |

Other observed variables of interest: `PE/KEK/db/dbx` under UEFI GUID `8BE4DF61-93CA-11D2-AA0D-00E098032B8C`, `FirmwareSecurityMitigationsPolicy=0a000000`, `BootState=01`, `RecoveryPolicy=No` property on `MacEFIManager`.

## Commands

Run **on the T2** over the palera1n SSH session as root:

```sh
# Show current values
nvram -m -x "94B73556-2197-4702-82A8-3E1337DAFBFB:AppleSecureBootPolicy"
nvram -m -x "94B73556-2197-4702-82A8-3E1337DAFBFB:AppleSecureBootUefiPolicy"
nvram -m -x "5EEB160F-45FB-4CE9-B4E3-610359ABF6F8:StartupManagerPolicy"

# Apply: No Security secure boot + external boot allowed
nvram -m "94b73556-2197-4702-82a8-3e1337dafbfb:AppleSecureBootPolicy=%00"
nvram -m "94b73556-2197-4702-82a8-3e1337dafbfb:AppleSecureBootUefiPolicy=%00"
nvram -m "5eeb160f-45fb-4ce9-b4e3-610359abf6f8:StartupManagerPolicy=%03"

# Force sync to storage
nvram -m -s "94b73556-2197-4702-82a8-3e1337dafbfb:AppleSecureBootPolicy=%00"
nvram -m -s "94b73556-2197-4702-82a8-3e1337dafbfb:AppleSecureBootUefiPolicy=%00"
nvram -m -s "5eeb160f-45fb-4ce9-b4e3-610359abf6f8:StartupManagerPolicy=%03"
```

The `%XX` syntax is parsed as a byte value. `nvram -m -x` prints `<string>%00</string>`; to verify the actual byte length look at `ioreg`:

```sh
ioreg -p IOService -r -c MacEFIManager -l -w0 | \
  grep -oE '"(94B73556-2197-4702-82A8-3E1337DAFBFB:AppleSecureBoot(Policy|UefiPolicy)|5EEB160F-45FB-4CE9-B4E3-610359ABF6F8:StartupManagerPolicy)"=\{[^}]*\}'
```

Observed after writing:

```
"94B73556-2197-4702-82A8-3E1337DAFBFB:AppleSecureBootUefiPolicy"={"Attributes"=7,"DataSize"=1,"DetailMask"=0,"Data"=<00>}
"94B73556-2197-4702-82A8-3E1337DAFBFB:AppleSecureBootPolicy"={"Attributes"=7,"DataSize"=1,"DetailMask"=0,"Data"=<00>}
"5EEB160F-45FB-4CE9-B4E3-610359ABF6F8:StartupManagerPolicy"={"Attributes"=7,"DataSize"=1,"DetailMask"=0,"Data"=<03>}
```

`ioreg` also showed `MacEFIManager` property `AppleSecureBootPolicy = 0`. The values survived a reboot and a later palera1n boot.

## Backup and restore

The script `scripts/t2-set-boot-policy.sh` supports `read`, `apply` and `restore`. Restore defaults to the observed factory-like values:

```sh
# Full Security + external boot off
nvram -m "94b73556-2197-4702-82a8-3e1337dafbfb:AppleSecureBootPolicy=%02"
nvram -m "94b73556-2197-4702-82a8-3e1337dafbfb:AppleSecureBootUefiPolicy=%02"
nvram -m "5eeb160f-45fb-4ce9-b4e3-610359abf6f8:StartupManagerPolicy=%00"
nvram -m -s "94b73556-2197-4702-82a8-3e1337dafbfb:AppleSecureBootPolicy=%02"
nvram -m -s "94b73556-2197-4702-82a8-3e1337dafbfb:AppleSecureBootUefiPolicy=%02"
nvram -m -s "5eeb160f-45fb-4ce9-b4e3-610359abf6f8:StartupManagerPolicy=%00"
```

Check the original values on your own machine before restoring; do not blindly trust another device's snapshot.

## Caveats and open issue

- **T2 chip secure boot remains enabled.** Apple's documentation says the Startup Security Utility policy applies to the Intel processor's chain of trust; the T2's own secure boot is always in effect.
- **Lower security:** No Security + external boot is a deliberate downgrade for recovery. Restore Full Security/Medium Security after installing macOS if desired, via Startup Security Utility in Recovery or these variables.
- **Not yet proven to affect the Intel startup manager on this Mac:** after applying these values, holding Option still produced no picker and went to Internet Recovery. The next investigation is whether the NVRAM snapshot used at Intel boot needs regeneration.
- **NVRAM snapshot / `MacEFIUtil -r`:** the `t2_efi_unlock` write-up describes deleting `/var/db/NVRAM_NEW.snapshot` and running `MacEFIUtil -r` in a T2 ramdisk to force NVRAM regeneration. `NVRAM_NEW.snapshot` and `MacEFI.hash` exist on this machine at `/private/var/db/`. We have not yet tested that regeneration path; it may be required for the Intel side to pick up policy changes reliably.
- **Writing while patched:** the writes were done in a palera1n-booted T2 kernel; `-s` synced and values were persisted. That is good, but does not by itself prove Intel UEFI consumed them.

## References

- hanakim3945, “Remove EFI lock of T2 Macs”, `t2_efi_unlock.md`: the two `nvram -m` commands and the NVRAM snapshot regeneration notes.
- munkireport/security `scripts/security.py`: `%03` = `EXTERNALBOOT_ON`, `%00` = `EXTERNALBOOT_OFF`.
- OpenCore Legacy Patcher `utilities.py`: `AppleImg4SbModeDisabled=0`, `Medium=1`, `Full=2`.
- Apple Platform Security: “Startup Security Utility on a Mac with an Apple T2 Security Chip”.
