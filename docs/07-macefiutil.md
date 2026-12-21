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

## Next-session experiment (safe first)

1. Run `scripts/t2-root-probe.sh probe`: this records `MacEFIUtil -h`, selected
   `strings`, read-only `-v` attempts for the three policy names, related files,
   USB visibility, and policy values.
2. Run `apply` to restore the inferred `AppleSecureBootUefiPolicy` to `%02` and
   reapply only `AppleSecureBootPolicy=%00` + `StartupManagerPolicy=%03`.
3. Reboot and test Option.
4. Only after examining the probe output: consider directed experiments with
   `MacEFIUtil -w`/`-v` (host NVRAM interface) or a controlled `-n` backup / `-r`
   restore cycle. Never run `-c` (clear all NVRAM), `-d`, or `-r` without a
   captured backup and a plan to restore it.
