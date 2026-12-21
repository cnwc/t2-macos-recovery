# 11 — Persistence findings: palera1n on T2 is semi-tethered

Date: 2026-12-21. Device: MacBook Air 2020 (A2179, MacBookAir9,1), T2 iBridge2,15,
BridgeOS 11.0 (24P6005).

## Result

Persistent root across a normal reboot is **not available** through the
`/Library/LaunchDaemons` approach. Root is re-applied per boot with palera1n
(checkm8), as documented by palera1n itself: the exploit is semi-tethered.

## Why the LaunchDaemon attempt failed

On the palera1n boot the root filesystem is mounted from the sealed APFS
snapshot:

- `/dev/disk1s1 on / (apfs, sealed, read-only)`
- `fsck_apfs` shows exactly one snapshot:
  `com.apple.os.update-69FF585FFAE6B9DF3C1CF801C25DE05B521EFF1911A44A4C6F9E3A712B4138D1A997B0BE4F602B559FD89F6102B7AD17`
- `/Library/LaunchDaemons` on that snapshot is empty.

When `/` was remounted `mount -uw /` and a plist was written to
`/Library/LaunchDaemons/com.g6.dropbear.plist`, it worked for that boot (the
dropbear log shows authenticated connections), but after a reboot the directory
was empty again. The write went to the live root volume, not the sealed snapshot
used at boot. `/private/var` is a separate persistent volume and did survive.

So a launchd job placed in `/Library/LaunchDaemons` cannot survive a normal boot
without modifying the sealed root snapshot (and its root hash/secure-boot
measurements), which is not a safe/reliable path here.

## What does persist

`/private/var/g6-persist/` survives normal reboots and palera1n reboots. It
contains the dropbear/mksh/binpack payload and a plist:

- `/private/var/g6-persist/com.g6.dropbear.plist`

That plist can be loaded manually after each palera1n boot:

```sh
/cores/binpack/bin/launchctl load /private/var/g6-persist/com.g6.dropbear.plist
```

This is only a per-boot helper: normal BridgeOS launchd does not scan
`/private/var` for startup plists.

## Built-in SSH gotcha found and cleared

Earlier testing with `launchctl unload -w /cores/binpack/Library/LaunchDaemons/dropbear-5.plist`
wrote a persistent disabled override for the label `dropbear-bridgeos-ncm` into
`/private/var/db/com.apple.xpc.launchd/disabled.plist`. That is why later
palera1n boots had no SSH on port 44 even though the kernel booted.

The file was backed up to `/home/cnw/g6/backups/t2-launchd/disabled.plist.before`
and reset to an empty dict on 2026-12-21. On the next palera1n boot the built-in
dropbear should work again without the `-T` fallback.

## Recovery fallback that worked while SSH was disabled

Run palera1n with `-T`:

```sh
palera1n -f -T -v
```

That enables the unauthenticated telnet daemon on port 46 on all interfaces
(link-local `fe80::cc6b:8cff:fea1:5559%enp4s0u1i1`). Port 46 gave a direct uid 0
shell after Telnet option negotiation. This was used to:

- inspect the sealed rootfs and `/private/var`
- recover the disabled `dropbear-bridgeos-ncm` state
- load `/private/var/g6-persist/com.g6.dropbear.plist` temporarily
- restore SSH on port 44 for the current boot

## Practical state

- Root now: yes, over SSH port 44 (`root` / `alpine`, link-local IPv6 on
  `enp4s0u1i1`), because the payload's launchd job is loaded manually.
- Root after normal reboot: no; the Mac returns to unrooted BridgeOS/globe.
- To regain root: put the Mac in DFU and run `palera1n -f -v` (the PC-side
  `scripts/t2-next-session.sh` automates the DFU/root/SSH/Cdc-NCM path). If
  built-in SSH is ever missing again, add `-T` and use port 46.
- `/private/var/g6-persist` payload and its plist survive; reuse them.

## Unattended re-root lean (2026-12-21)

Decision: automate the semi-tethered re-root rather than touch the sealed
snapshot/secure-boot measurements. Modifying the sealed root snapshot or
root_hash is the rejected alternative: it cannot be verified safely without
normal-boot tests and can put the T2 back at the "no recovery path" state.

Changes made for the unattended path:

- `scripts/t2-next-session.sh` now runs palera1n with `-T` by default
  (`PALERA1N_TELNETD=1`), detects whether SSH port 44 is listening, and if not
  uses the new `scripts/t2-telnet-exec.py` helper over port 46 to load
  `/private/var/g6-persist/com.g6.dropbear.plist` from the persistent payload.
- Once SSH is open, the script closes telnetd with
  `launchctl bootout system/telnetd` (never `unload -w`, which caused the
  persistent disabled override).
- `SUDO_ASKPASS` and `SSH_ASKPASS` are honoured so the whole re-root can run
  unattended from a DFU watcher; `PALERA1N_TIMEOUT` default is now 180 s.

Verified on 2026-12-21 against the live root: `t2-telnet-exec.py` negotiated the
telnet options and executed commands on port 46; `launchctl bootout system/telnetd`
closed port 46 without touching `/private/var/db/com.apple.xpc.launchd/disabled.plist`;
`bash -n` and `py_compile` pass.

## Normal-boot launchd hook audit (2026-12-21, negative)

To check for a persistent path that does not require touching the sealed root
snapshot, all 97 built-in `/System/Library/LaunchDaemons` property lists were
pulled from the rooted T2 and parsed on the host:

- no job has `WatchPaths`, `QueueDirectories`, or `StartOnMount`;
- no `ProgramArguments` targets a writable `/private/var` path;
- the only `/private/var` references are the `com.apple.remoted` malloc-log
  directory, `com.apple.logd`'s `/var/run/syslog` socket, and a non-executable
  reference in `com.apple.corespeechd`;
- `com.apple.mobile.softwareupdated` and `com.apple.bridgeOSUpdated` run as
  `mobile` against signed framework paths, not from user-writable config;
- `atrun`/`cron` are not present in the BridgeOS image; `/private/var/at/jobs`
  exists but nothing consumes it.

So `/private/var` alone does not give a normal-boot root execution hook. The
current rootfs snapshot + secure-boot root hash remain the only route to a
truly boot-persistent launchd job, and that remains the rejected path.

A local backup of the persistent payload was saved to
`/home/cnw/g6/backups/t2-payload/g6-persist/` (outside the repo; proprietary
BridgeOS helpers are not committed).

## Boot-arg quick check (2026-12-21)

Fetched Apple's open-source `xnu` `bsd/kern/bsd_init.c` to check for a simple
boot-arg init override. There is no `-init` / `init_prog` parser there; the
single-user path is `-s` (RB_SINGLE), and BridgeOS's sealed rootfs has no
`/sbin/sh` (only `/cores/binpack/bin/sh` after palera1n). `bsdmgpath` is the
BaseSystem disk-image path, not a general custom-init hook. This reinforces the
decision to keep the semi-tethered re-root automation rather than chase a
normal-boot boot-arg shortcut.

## BridgeOS launchd boot-path correction (2026-12-21)

Pulled `/sbin/launchd` from the rooted T2 and inspected its embedded bootstrap
config (`<key>Bootstrap</key> ... <key>Paths</key>`). BridgeOS launchd scans
only:

- `/System/Library/LaunchDaemons`
- `/System/Library/LaunchAngels`
- `/AppleInternal/Library/LaunchDaemons`
- `/AppleInternal/Library/LaunchAngels`
- `/System/Library/DeveloperModeLaunchDaemons`

It does **not** scan `/Library/LaunchDaemons` or `/Library/LaunchAgents`.
`/AppleInternal` does not exist on the rootfs (`/private/preboot/<uuid>/AppleInternal`
exists on preboot, but is not mounted at `/AppleInternal`), and the
DeveloperMode directory is on the sealed rootfs (contains only
`com.apple.instruments.deviceservice` and `com.apple.sysmond`, both gated by
`LimitLoadToDeveloperMode`; write test returns `Read-only file system`).

So the earlier `/Library/LaunchDaemons/com.g6.dropbear.plist` attempt was
doubly ineffective on a normal boot: it was on the live root volume rather
than the sealed snapshot, and `/Library/LaunchDaemons` is not even in the
BridgeOS launchd search path. This closes the normal-boot LaunchDaemon route.
