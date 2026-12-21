# 09 — Target Disk Mode over USB-C (T2) and revised priorities

Status: preparing/experimenting. No disk writes attempted yet.

## Why Target Disk Mode (TDM) is worth testing

TDM is an Apple firmware boot mode, but it is not limited to Apple's recovery workflow: for us it is
a way to expose the Mac's internal NVMe SSD to the Linux PC without booting macOS or external media.
If the internal SSD appears, we can partition/format it from the PC and write the offline macOS 12
installer we already built (or a smaller bootstrap/installer volume) onto the internal disk. That
bypasses the startup-manager/external-media path entirely, because the internal disk is the normal
boot target. This is independent of `StartupManagerPolicy`.

## Hardware/protocol facts

- Apple USB Target Disk Mode is **not** standard USB mass storage. A Mac in TDM enumerates as:
  - vendor `05ac`, product `1800`,
  - USB class `0xdc` (Diagnostic), subclass `0x02` (Target Disk Mode), protocol `0x01`,
  - a USB BOT/SCSI transport with Apple-specific SCSI LUNs (control, AppleKeyStore,
    effaceable storage, and the disk LUN).
- Linux's normal `usb-storage` driver does not bind this class/vendor combination. There is an
  old experimental out-of-tree driver: `rickmark/apple_utdm` (`apple_usb_tdm.c`). It is not in the
  running kernel (`modinfo apple_utdm` → not found); the PC also has no Thunderbolt controller, so
  the Thunderbolt-only `targetdm` driver is not usable here.
- Per the protocol write-up, USB UTDM requires a **USB 3.0-capable connection** (all USB3 pins and
  a USB3 controller); it does not work over USB 1.x/2.0 cables/controllers. A USB-C charging cable
  may be USB2-only. The current T2 NCM connection enumerates at 480 Mbit/s (`speed=480`, USB 2.10),
  so that reading alone does not prove the cable is USB3 — the T2 controller interface may itself
  be high-speed. Test TDM with a known USB3/Thunderbolt USB-C cable in a USB3 port.
- Apple's boot-mode table: start the Mac with the **T** key held down for Target Disk Mode. If TDM
  fails to appear, check the screen, cable, port, and try again; the T2 may also require the
  security policy to allow it (our `AppleSecureBootPolicy=%00`, `StartupManagerPolicy=%03` are
  already written, though whether the Intel boot path picks them up is unproven).

## Current USB state mismatch (2026-12-21 evening)

The Mac is **not** in `05ac:1227` DFU right now. The PC sees:

- `05ac:8600` Apple T2 Controller, NCM interface responds to IPv6 ping at
  `fe80::cc6b:8cff:fea1:5559%enp4s0u1i1`,
- but SSH port 44 is **connection refused** (no palera1n root shell active).

At 17:28:52 the PC briefly saw `05ac:1227` DFU, then at 17:29:00 it re-enumerated as `8600`.
So either the Mac left DFU into bridgeOS/normal state, or a palera1n run did not leave the root
SSH listener up. For TDM, no DFU/root is required — force off and boot with **T**.

## Immediate test

Run the host probe before starting the Mac:

```bash
cd /home/cnw/project/t2-macos-recovery
./scripts/t2-target-disk-probe.sh
```

Then on the Mac:

1. Force off: hold Power ~10 s, wait 5 s.
2. Connect the USB-C data cable to the PC (prefer a USB3/Thunderbolt-capable cable and USB3 port).
3. Press Power, immediately hold **T**, and keep holding until the Target Disk Mode icon/screen
   appears (or for ~10–15 s).
4. Watch the probe output on the PC.

Expected success signature:

- `05ac:1800` with class `dc:02:01`, ideally USB speed `5000` (or higher).
- Current failure signatures:
  - no Apple USB device → cable/port/key-combo/physical issue;
  - `05ac:8600`/`1227`/`4141` or normal boot PID → Mac did not enter TDM;
  - `05ac:1800` but no `/dev/sd*` block device → TDM reached; Linux driver needed.

## Driver path (after `05ac:1800` is confirmed)

- `rickmark/apple_utdm` is old and incomplete (probe1/probe2 handling, old kernel APIs; source has
  `#include <usb.h>` and stale signatures). It will need porting to the NixOS 7.3.5-zen kernel.
- The kernel does export `usb_stor_probe1` / `usb_stor_probe2` in `Module.symvers`; headers/dev
  output are available locally at `/nix/store/2gc5rgjis8dnld1nj6s6mvnnvb0fjgf5-linux-zen-7.3.5-dev`.
- A possible faster path: write a small USB BOT/SCSI client in userspace or adapt the old module to
  register a SCSI host; do not assume the old repo builds or works as-is.
- Once exposed, verify partition table/SSD state read-only before any write.

## Revised priority list

1. **Test TDM over USB-C now** (fast physical test, no boot-policy changes). If the disk appears,
   write the offline installer to the internal SSD from the PC and boot internally. This is the
   most direct route and does not depend on Internet Recovery or Wi-Fi throughput.
2. **Exploit-first boot experiments (parallel, not limited to Apple's intended restore):**
   - DFU/USB-C `idevicerestore` only restores BridgeOS — that is the limit of the standard tool,
     not of checkm8/palera1n/PongoOS root.
   - With palera1n T2 root, inspect/patch `MacEFIUtil` and its host NVRAM interface to force
     `efi-boot-device`/next boot; investigate PongoOS payload/custom UEFI boot options (OpenCore/patched
     MacEFIUtil) as a research track.
   - The T2 itself sees internal disks (`/dev/disk0..3` earlier); exploit code may be able to set
     boot state or expose/select internal boot from the T2 side without the startup manager.
3. **Local recovery cache + RecoveryOS** remains a fallback, but no longer first: the Mac's
   Internet Recovery picker exposes only Wi-Fi (no wired option without a compatible USB-C Ethernet
   adapter), and the downloader is slow. If used, redirect only `oscdn.apple.com` to the direct PC
   server, keep `osrecovery.apple.com` real, and use range/multipart serving; once RecoveryOS loads,
   use Terminal/Disk Utility to inspect/bless the USB installer rather than re-downloading macOS.

## Exploit-side TDM trigger experiment (2026-12-21 17:39–17:43)

After re-entering DFU, palera1n v2.4 ran checkm8/PongoOS and booted the T2 kernel; the patched
cdc_ncm bound and root SSH on port 44 worked. `MacEFIUtil -h` confirmed the real write interface:

```
Usage: MacEFIUtil [-hVc] [-i [MEFI path]] [-s <plist file name>]
       [-v <nvram variable name>] [-w <nvram variable name>=<nvram variable value>]
```

Research found an Apple NVRAM boolean used by the Intel/T2 boot path:

```
enter-tdm-mode  Enter USB Target Disk Mode  boolean  macOS/Intel
```

It also appears in T2 `ioreg` NVRAM stats (`"02:enter-tdm-mode"={"Present"=No,"Read"=1}`),
meaning the firmware read it during boot. We set it through the T2 host NVRAM store:

```sh
G=7c436110-ab2a-4bbb-a880-fe41995c9f82
nvram -m "$G:enter-tdm-mode=%01"
nvram -m -s "$G:enter-tdm-mode=%01"
```

`MacEFIUtil -v "$G:enter-tdm-mode"` returned `%01`, so the write was visible to the host
interface. We then rebooted from T2 root. Result: the T2 came back as `05ac:8600` Apple T2
Controller with the NCM link up, but SSH port 44 was refused and the PC did **not** see
`05ac:1800` UTDM. The reboot did not leave a palera1n root shell and did not enter TDM.

Interpretation so far: `nvram -m -s` wrote the value into the Mac NVRAM store, but either the
trigger requires a cold power cycle of the Intel boot path (T2 reboot may not reset/reboot the
Intel side the same way), or the UEFI/bootloader consumes a different semantic/namespace for
`enter-tdm-mode` than the T2-readable store. Next test is a physical force-off + power-on
(without holding T first) to see whether the persisted variable triggers UTDM; if not, test
holding T, then inspect the variable after a cold boot via a fresh palera1n root session.

Reusable T2-side script: `scripts/t2-tdm-trigger.sh [read|set|clear]`. It backs up the NVRAM
snapshot, writes/syncs the variable, and verifies with `nvram -m -x` and `MacEFIUtil -v`.

### Cold-boot / T-key result (2026-12-21 ~17:45–17:47)

Neither the plain cold power-on (testing the persisted `enter-tdm-mode`) nor holding **T** produced
`05ac:1800`. The PC-side watcher recorded both reboots re-enumerating only as `05ac:8600` Apple T2
Controller at 480 Mbit/s; no UTDM device appeared. This means either:

- startup key handling/TDM is not reaching the Intel UEFI boot path on this broken install (Option,
  Command-R and T have all been ignored across attempts), or
- `enter-tdm-mode` was not consumed under the GUID/namespace we wrote (or requires a different
  `MacEFIUtil -w` host-write / T2-own NVRAM path), or
- UTDM requires a USB3-capable cable/port and the current cable/port is USB2 (480 Mbit/s); the
  USB3-only UTDM warning is significant.

Next: re-enter DFU and use `scripts/t2-tdm-investigate.sh` (read-only) to check whether
`enter-tdm-mode` persisted, which GUID/namespace/firmware component read it, what the T2 own NVRAM
contains, and MacEFIManager statistics after a cold boot. Also try writing the variable via
`MacEFIUtil -w` and bare T2 `nvram`, and try TDM with a confirmed USB3 cable/drive if available.

### Port/cable finding (2026-12-21 ~17:52)

- **Mac side:** MacBook Air 2020 (A2179) has **two identical Thunderbolt 3 / USB-C ports**, both
  supporting USB 3.1 Gen 2 (up to 10 Gb/s), DisplayPort and Thunderbolt 3. There is not a separate
  USB2-only port on the Mac.
- **PC side:** the Mac has been on PC USB bus 3, whose root hub `usb3` is **480 Mbit/s (USB2)**.
  The PC has USB3 (10 Gbit/s) root hubs on buses 2, 4 and 6. Use a physical USB3 port on the PC
  (usually USB-SS/blue or rear I/O) and a USB3/Thunderbolt-capable USB-C cable. A USB-C charge
  cable may be USB2-only.
- **New device while testing T:** from 17:51:52 the Mac enumerates as `05ac:7302`, product
  **Macintosh**, class `0x11` (USB Billboard), low speed 1.5 Mbit/s, no endpoints — instead of the
  previous `05ac:8600` T2 Controller. This is **not** the UTDM disk interface (`05ac:1800`, class
  `dc:02:01`). It may be a TDM/alternate-mode side channel exposed because the current path is
  USB2-only; the real UTDM device may require the USB3 SuperSpeed connection. Try the same TDM
  boot on a PC USB3 port (and USB3 cable) and watch for `05ac:1800`.

## What "Internet Recovery has no wired option" means

The Recovery network picker only lists interfaces the firmware recognizes. USB-C Ethernet adapters
vary in recovery-mode support; without one, the picker will offer Wi-Fi only. The PC cannot become a
Mac recovery USB-Ethernet adapter by plugging a cable. TDM is a direct Mac↔PC path and does not need
a network at all.

## T2-own NVRAM namespace finding (2026-12-21 late)

On the current palera1n root boot, `/usr/sbin/nvram` exists (not
`/usr/bin/nvram`; the earlier investigate script had the wrong hardcoded path
and failed silently). Re-reading the two NVRAM stores exposed the mistake in
the `enter-tdm-mode` test:

- **Bare `nvram` reads T2's own NVRAM.** It contains `auto-boot=true`,
  `bootdelay=0`, `boot-breadcrumbs`, `boot-args` (empty), battery health and
  panic telemetry.
- **`nvram -m` reads/writes the Mac NVRAM store** used by the host EFI side.
  It held our earlier `7c436110-...:enter-tdm-mode=%01`, and `MacEFIManager`
  showed the variable with `Data=<01>`.
- The boot-time ioreg NVRAM statistics (`02:enter-tdm-mode`) match the
  **T2-own** store: it showed `{"Present"=No,"Read"=1}` even while the Mac store
  held `%01`. Those stats come from the T2's NVRAM namespace, not the Mac store.
- T2-own `enter-tdm-mode` was absent. Trying binary writes failed: `nvram -b`
  (1-byte `0x01`) and `enter-tdm-mode=01` both returned `invalid argument`;
  `enter-tdm-mode=true` succeeds and is stored as the boolean `<true/>`:

```sh
/usr/sbin/nvram enter-tdm-mode=true
/usr/sbin/nvram -s enter-tdm-mode=true
/usr/sbin/nvram -x enter-tdm-mode
# <key>enter-tdm-mode</key> <true/>
```

The T2-own NVRAM was backed up first to
`/private/var/root/nvram-t2-before-tdm.plist`. `t2-tdm-trigger.sh` was
corrected to read/write the T2-own boolean and to use `/usr/sbin/nvram`;
`t2-tdm-investigate.sh` also points at `/usr/sbin/nvram`.

This is now the most likely reason the earlier cold boot / T-key test did not
enter TDM: we had set the value only in the Mac NVRAM store. `enter-tdm-mode`
is currently `true` in the T2-own store, synced, with no reboot attempted in
this session. Next: a normal power-on should be checked on the PC for
`05ac:1800` UTDM; if it still does not appear, inspect `02:enter-tdm-mode`
stats after that boot to see whether T2 read it as present.

### Live ioreg stats confirmation (2026-12-21 late, no reboot)

After setting the T2-own `enter-tdm-mode=true`, the live `ioreg` NVRAM
statistics changed without a reboot:

```
"02:enter-tdm-mode"={"Read"=16,"Write"=2,"Present"=Yes,"Size"=4}
```

Compare the earlier boot-time snapshot `{"Present"=No,"Read"=1}` (and the
Mac-store `%01` / `MacEFIManager Data=<01>`, which left the T2-own stat at
`Present=No`). So the T2 NVRAM namespace now has the 4-byte `true` value and
the firmware has read and written it. `02:target-uuid` remains absent
(`Present=No`); no other TDM-related T2 variable is required based on this
snapshot. No reboot has been done; the next normal boot is the test for
`05ac:1800` UTDM. `t2-tdm-trigger.sh read` now prints this live stat too.

## Normal reboot test result (2026-12-21 20:14)

With the T2-own `enter-tdm-mode=true` set and live `ioreg` showing
`"02:enter-tdm-mode"={"Read"=18,"Write"=2,"Present"=Yes,"Size"=4}`, triggered a
normal reboot from the active palera1n root with `/cores/binpack/sbin/reboot`
(`/sbin/reboot` is absent and `reboot` is not in the default PATH).

PC-side USB watcher (bus 3, USB-C/ASMedia port):

```
20:14:30 Apple devices: (('3-1', '05ac', '8600', 'Apple T2 Controller', '480', '3', '1'),)
20:14:34 Apple devices: ()
20:14:43 Apple devices: (('3-1', '05ac', '8600', 'Apple T2 Controller', '480', '3', '1'),)
```

Result: the Mac came back only as `05ac:8600` Apple T2 Controller (480 Mbit/s,
cdc_ncm interfaces); **no `05ac:1800` UTDM device appeared**. The T2 NCM peer
is still `fe80::cc6b:8cff:fea1:5559%enp4s0u1i1`; ports 44 and 46 are closed and
the SSH root shell is gone, confirming the expected semi-tethered normal boot.

Conclusion: setting the T2-own `enter-tdm-mode` boolean to `true` was not enough
by itself to trigger Target Disk Mode on a normal reboot. Next needs re-root via
DFU and inspection of `02:enter-tdm-mode` after this boot. Candidate follow-ups:
try the Mac-store variable as a proper boolean `true` (the Mac store still held
the 1-byte `%01` from the earlier test, which may be an invalid boolean), and
otherwise inspect boot policy / `boot-command` / `target-uuid` / `X86OSBooted`
state to see whether the TDM path is reached at all.

### Second reboot with proper sync (2026-12-21 20:22)

The post-reboot palera1n root showed the earlier `enter-tdm-mode=true` was
absent from the T2-own NVRAM (`data was not found`; `02:enter-tdm-mode` stat
`{"Present"=No,"Read"=3}`). Cause: `nvram` executes options in order, so
`nvram -s enter-tdm-mode=true` ran `-s` *before* the assignment and never
synced the new value. Fixed `t2-tdm-trigger.sh` to run `nvram
enter-tdm-mode=true` followed by a separate `nvram -s`, then re-set the value
and verified `Present=Yes Size=4` and telnetd closed.

Second normal reboot test: PC watcher saw `05ac:8600` disappear at 20:22:38 and
re-enumerate at 20:22:44; still **no `05ac:1800` UTDM**. No Wi-Fi client joined
the router. Next: re-root via DFU and inspect whether the synced T2-own value
survived this boot, and if it did, investigate why TDM is not engaging; if it
did not, the T2-own NVRAM write path needs a different persistence method.

### T2-own vs Mac NVRAM store: third reboot test (2026-12-21 20:28)

After the second reboot, palera1n root was recovered via DFU (the launcher now
waits for port 44/telnet before falling back). Inspection showed:

- T2-own `enter-tdm-mode` was **absent again** (`data was not found`; ioreg
  `"02:enter-tdm-mode"={"Present"=No,"Read"=2}`), even after setting it and
  running `nvram -s` as a separate command. The T2-own variable does not survive
  a normal reboot, so it is not a persistent trigger.
- The Mac NVRAM store value did survive both reboots (it still read `%01`).
- `nvram -m "$VAR=true"` stores a 4-byte `"true"` string (not 1-byte `%01`):
  `nvram -m -x` shows `<string>true</string>`, `MacEFIUtil -v` shows `true`, and
  `MacEFIManager` shows `Data=<"true">` (DataSize=4). Backed up the pre-change
  snapshot as `/private/var/db/NVRAM_NEW.snapshot.pre-tdm-bool`.
- Updated `t2-tdm-trigger.sh` to write the Mac-store `true` value (and keep the
  T2-own attempt only as best effort). Committed `266b6e4`.

Third normal reboot test with Mac-store `enter-tdm-mode=true`:

```
20:28:50 Apple devices: (('3-1', '05ac', '8600', 'Apple T2 Controller', '480', '3', '1'),)
20:28:50 Apple devices: ()
20:28:56 Apple devices: (('3-1', '05ac', '8600', 'Apple T2 Controller', '480', '3', '1'),)
```

Still no `05ac:1800` UTDM. Router wireless stations showed G6 and iPhone, not the
Mac. Next: re-root via DFU and verify whether Mac-store `true` survived this boot,
then inspect other boot-path variables/conditions (e.g. `target-uuid`, USB
SuperSpeed cable/port, boot policy) before another reboot attempt.

### USB2-only link hypothesis before further NVRAM tests (2026-12-21 20:33)

Current host enumeration shows the Mac only on USB bus 3 at 480 Mbit/s
(`3-1 05ac:8600`, USB version 2.10); the 10 Gbit/s SuperSpeed buses (4 and 6)
have no devices. The UTDM target (`05ac:1800`, class `dc:02:01`) is documented
as a USB3 device. If the USB-C cable is a USB2-only charge cable, TDM could
have engaged without `05ac:1800` ever enumerating on this host.

Cheap check before more DFU/NVRAM work: confirm whether the Mac screen shows a
Target Disk Mode/Thunderbolt icon and try a known USB3/Thunderbolt-capable
USB-C cable on the same motherboard USB-C port. If TDM is not actually engaged
or no USB3 cable is available, TDM is optional: pivot to booting the Mac's own
RecoveryOS or the offline USB installer instead (the goal is installing macOS,
not TDM itself).
