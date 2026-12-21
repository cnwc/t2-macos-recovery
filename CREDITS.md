# Credits and sources

## Tools used

- **checkm8 / pongoOS / palera1n** — bootrom exploit and bridgeOS jailbreak used to get root on the T2.
  - https://github.com/palera1n/palera1n
  - https://github.com/checkra1n/pongoOS
- **libimobiledevice / idevicerestore / libirecovery / usbmuxd** — T2 DFU revive and restore on Linux.
  - https://github.com/libimobiledevice/idevicerestore
  - https://github.com/libimobiledevice/libirecovery
- **SlickStick** — building a bootable macOS installer USB from Linux.
  - https://github.com/mjevange/slickstick
- **OpenCore Legacy Patcher** — policy-value reference for `AppleSecureBootPolicy`.
  - https://github.com/dortania/OpenCore-Legacy-Patcher

## Research and value references

- **hanakim3945 — “Remove EFI lock of T2 Macs” / `t2_efi_unlock.md`** — NVRAM boot-policy commands:
  - `nvram -m 94b73556-2197-4702-82a8-3e1337dafbfb:AppleSecureBootPolicy=%00`
  - `nvram -m 5eeb160f-45fb-4ce9-b4e3-610359abf6f8:StartupManagerPolicy=%03`
  - Mentions removing `/var/db/NVRAM_NEW.snapshot` and triggering regeneration with `MacEFIUtil -r`.
  - https://github.com/hanakim3945/hanakim3945.github.io/blob/main/src/content/posts/t2_efi_unlock.md
- **munkireport/security — `scripts/security.py`** — T2 external-boot check:
  - `StartupManagerPolicy` `%03` = `EXTERNALBOOT_ON`, `%00` = `EXTERNALBOOT_OFF`.
  - https://github.com/munkireport/security/blob/master/scripts/security.py
- **5T33Z0/OC-Little-Translated — `Terminal_Commands.md`** — `AppleSecureBootPolicy` values:
  - `%00` = No Security, `%01` = Medium Security, `%02` = Full Security.
  - https://github.com/5T33Z0/OC-Little-Translated/blob/master/Terminal_Commands.md
- **HereLiesAz/Burning-iBridge — `docs/bridgeos-api-reference.md`** — T2/bridgeOS API inventory and NVRAM observations.
  - https://github.com/HereLiesAz/Burning-iBridge/blob/main/docs/bridgeos-api-reference.md
- **Apple Platform Security — Startup Security Utility on a Mac with an Apple T2 Security Chip**
  - https://support.apple.com/guide/security/startup-security-utility-secc7b34e5b5/web
- **Acidanthera OpenCorePkg / AppleImg4Verification.h** — Secure Boot policy enum origin.
  - https://github.com/acidanthera/OpenCorePkg

## SlickStick documentation used

- `docs/intel.md` in SlickStick: Intel Macs boot a USB installer from the HFS+ volume's blessed `boot.efi`; T2 secure boot was not tested upstream, hence the optional HFS+ bless.
- https://github.com/mjevange/slickstick/blob/main/docs/intel.md
