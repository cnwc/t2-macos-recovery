# 07 — `MacEFIUtil` findings (bridgeOS 11.0 / 24P6005)

## How this was obtained

The exact signed iBridge2,15 firmware matching this machine is public:

- Version 11.0 (24P6005), board J230kAP, T8012.
- URL from ipsw.me API: `https://api.ipsw.me/v4/device/iBridge2,15?type=ipsw` (the 11.0 entry).
- Downloaded file: `iBridge2,15_11.0_24P6005_Restore.ipsw`, 742,648,126 bytes,
  SHA-256 `a05d18e176ca66838c00aac28164850c3c2e30fc65e209a1425b2947141b5c1b`.

Inside the IPSW:

- `141-53221-005.dmg` is the APFS bridgeOS root filesystem (172 MiB compressed).
  Extract its `3_Apple_APFS` partition and mount with `apfs-fuse`:

  ```sh
  unzip iBridge2,15_11.0_24P6005_Restore.ipsw 141-53221-005.dmg
  7z e 141-53221-005.dmg 3_Apple_APFS > /tmp/bridgeos_11_root.apfs
  apfs-fuse /tmp/bridgeos_11_root.apfs /tmp/apfsmnt &
  ```

- `/usr/bin/MacEFIUtil` (97,808 bytes) is in that rootfs.
- `/usr/bin/MacEFIUtil` is also what a palera1n-rooted T2 exposes directly at
  `/usr/bin/MacEFIUtil`.

The other two DMGs (`141-53236-005.dmg`, `141-53268-005.dmg`) are not supported
by p7zip's Dmg reader (`Can not open as [Dmg]`); they were not needed here.

## Actual `MacEFIUtil` v0.2.9 interface

The binary's `-h`/`--help` string:

```
Usage: MacEFIUtil [-hVc] [-i [MEFI path]] [-s <plist file name>]
       [-v <nvram variable name>] [-w <nvram variable name>=<nvram variable value>]

-i, --init       Initialize the eSPI interface with an optional fully qualified path
                 to the MEFI IMG4.
-s, --x86Vars    Parse the passed plist and add the requested NVRAM variables.
-v, --readVar    Read the specified NVRAM variable.
-w, --writeVar   Write the specified payload to the NVRAM variable.
-c, --clear      Clear the entire NVRAM dictionary.
-V, --version    Display version information.
-h, --help       Display this list of options.
```

The actual second getopt string in the binary is
`:anrmqci::s:v:w:d:l:t:`. Disassembly of `main` maps the hidden single-letter
options to these calls:

| Option | Handler | Meaning / printed text |
|---|---|---|
| `-a` | `EFIHostInterface::save_espi_snapshot()` | “Saving eSPI snapshot” |
| `-n` | `NvramHostInterface::saveNVRAMToFile()` | “Saving NVRAM file” |
| `-r` | `NvramHostInterface::restoreNVRAMFromFile()` | **“Restoring NVRAM file”** |
| `-m` | `EFIHostInterface::save_me_region()` | “Saving ME file(s)” |
| `-q` | `EFIHostInterface::restore_me_region()` | “Restoring ME file(s)” |
| `-d <name>` | `NvramHostInterface::deleteNVRAMVariable()` | Delete one NVRAM variable |
| `-l <plist>` | `NvramHostInterface::setNVRAMVariablesFromPropertyListFile(...)` | plist-based NVRAM handling |
| `-i` | `EFIHostInterface::init_espi_firmware()` | Init eSPI, optional MEFI path |
| `-c` | `NvramHostInterface::nvramClear()` | Clear entire NVRAM dictionary |
| `-s <plist>` | plist → NVRAM variables | native `--x86Vars` |
| `-w <name>=<payload>` | `setNVRAMVariableValue()` | native `--writeVar` |
| `-v <name>` | `getNVRAMVariableValue()` | native `--readVar` |

**`-r` is not a regeneration flag.** It calls `restoreNVRAMFromFile()` and prints
`Restoring NVRAM file`. Therefore the hanakim/efiunlock recipe
(`rm /var/db/NVRAM_NEW.snapshot`; `MacEFIUtil -r`) cannot be assumed to mean
“delete snapshot and ask the tool to regenerate a fresh one.” It may mean
restore from a saved NVRAM file, and we have **not** verified what file it reads
or whether it recreates a deleted snapshot. Do not delete the snapshot and run
`-r` blindly; capture `MacEFIUtil -h`, `-v` and the related file paths first.

Other binary evidence:

- The tool is dynamically linked to `/usr/lib/libMacEFIHostInterface.dylib` and
  `/usr/lib/libMacEFIManagerUC.dylib` (not standalone files in the rootfs; they
  are in the dyld shared cache).
- Strings mention `/var/db/NVRAM_SETTINGS.plist` and
  `/var/MobileSoftwareUpdate/x86nvram.plist`.
- `nvram` utility in the same rootfs documents:
  ```
  -m  set nvram variables on macOS from bridgeOS
  ```
  which matches the `nvram -m` writes already used.
- `MacEFIMultiversePlugin` imports `_createNvramHostInterface`, `_saveNVRAMSnapshot`,
  `_saveeSPISnapshot`, `_setNVRAMVariable`.

## Runtime observations (palera1n-rooted T2, 2026-12-21 ~16:58)

- `/usr/bin/MacEFIUtil` exists on the live T2 (97,808 bytes) and prints `dev-fused: no.`
  on startup; `-h`, `-v` still work on this non-dev-fused unit.
- `-v` variable names must be **GUID-qualified**:
  `94b73556-2197-4702-82a8-3e1337dafbfb:AppleSecureBootPolicy` works; bare
  `AppleSecureBootPolicy` returns `failed to get NVRAM variable ..., ret=0xe00002f0`.
- After `t2-root-probe.sh apply` (backup + `nvram -m -s`):
  `MacEFIUtil -v` returned `%00` for `AppleSecureBootPolicy`, `%02` for
  `AppleSecureBootUefiPolicy` (restored to the observed baseline) and `%03` for
  `StartupManagerPolicy`. The pulled snapshot matched.
- `7c436110-ab2a-4bbb-a880-fe41995c9f82:efi-boot-device` and `...:efi-boot-device-data`
  are absent (not found).
- On T2 `ioreg -p IOUSB` shows only Root, and `/dev/disk0..3` are its internal disks;
  T2 does not see downstream USB storage (external ports belong to the Intel side),
  so T2 disk absence is not proof that the USB stick is not attached to the Mac.
- `-w`, `-n`, `-r` were not exercised; treat them as untested and back up first.

## Next-session experiment (safe first)

1. Run `scripts/t2-root-probe.sh probe`: this records `MacEFIUtil -h`, selected
   `strings`, GUID-qualified `-v` reads, related files, T2-side USB visibility, and policy values.
2. Run `apply` to restore the inferred `AppleSecureBootUefiPolicy` to `%02` and
   reapply only `AppleSecureBootPolicy=%00` + `StartupManagerPolicy=%03`.
3. Reboot and test Option.
4. Only after examining the probe output: consider directed experiments with
   `MacEFIUtil -w`/`-v` (host NVRAM interface) or a controlled `-n` backup / `-r`
   restore cycle. Never run `-c` (clear all NVRAM), `-d`, or `-r` without a
   captured backup and a plan to restore it.
