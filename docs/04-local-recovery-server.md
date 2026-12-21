# 04 — Local recovery server

To avoid the Internet path timing out, we made a local HTTP server answer the Apple recovery requests and serve a pre-downloaded `BaseSystem.dmg` + chunklist. The Mac still timed out on Wi-Fi, but the server is useful for debugging and as a fallback on a faster link.

## What the Mac asks for

During Internet Recovery the Mac contacts `osrecovery.apple.com` through HTTPS and receives a recovery-image description containing URLs/tokens for `oscdn.apple.com` (BaseSystem image and chunklist). In the lab setup:

1. Router DNS overrode `osrecovery.apple.com` and `oscdn.apple.com` to the router's LAN IP.
2. Router redirected HTTP/HTTPS/port 80 traffic to the PC through a reverse SSH tunnel (or directly if the server runs on the router).
3. `local-recovery-server.py` answered:
   - `POST /InstallationPayload/RecoveryImage` (or similar path) with a captured/valid recovery response.
   - `GET .../BaseSystem.chunklist` with the chunklist bytes.
   - `GET .../BaseSystem.dmg` with single-range, suffix-range and multipart-byte-range support.

The captured response body contains short-lived Apple tokens and session IDs; the real values are **not** stored in this repo. The checked-in server uses a placeholder cookie and expects you to provide your own response file.

## Files expected next to the server (or in `RECOVERY_DIR`)

- `BaseSystem.dmg` — the recovery image matching the response/chunklist (sizes seen in this work: ~624 MB and ~888 MB for different catalog versions).
- `BaseSystem.chunklist` — matching chunklist.
- `osrecovery-response.txt` — raw POST response body (AP/AU/AH/AT/CU/CH/CT fields) captured from a real recovery request.
- Optional logs: `server.log`.

Run:

```sh
RECOVERY_DIR=/path/to/recovery-local python3 scripts/local-recovery-server.py 8080
```

Then point the router's DNS/HTTP redirection at `<host>:8080` and boot the Mac into Internet Recovery.

## Why it still timed out

Even with the server on the LAN:

- The Mac's recoveryOS Wi-Fi power-save kept the download to ~0.5–1.1 MB/s.
- The downloader aborted at ~37–48% with `-2003F` again.

Changes tried while debugging:

- Raised the router's Dropbear SSH channel window from 24 KB to 10 MB (the reverse tunnel had been a ~0.5 MB/s bottleneck).
- Set the 5 GHz AP DTIM period from 2 to 1.
- Temporarily disabled router download SQM during large downloads (restored afterward).

The server's log records client ranges and disconnects; useful to distinguish a network stall from a Mac-side timeout. For the actual recovery run, a wired or faster/more stable connection is likely required.

## 2026-12-21 direct-cache revival (USB stick path abandoned)

Decision: stop trying to boot the offline USB stick; use genuine Internet Recovery with the local `oscdn` cache.

### Why the earlier local run was wrong

- `/home/cnw/g6/recovery-local/BaseSystem.dmg` symlink pointed at the 653,691,436-byte (macOS 12) pair while the Mac's Internet Recovery requested the 888,615,275-byte `093-10615` image. `server4.log` shows the server started with `dmg=653691436`, so it served a mismatched total size under the Mac's ranges.
- Both local pairs are valid Apple-signed chunklist/image pairs. Fresh Apple metadata (macrecovery, product `093-10615`) was fetched with `AssetToken`; direct Apple-IP fetch bypassing the router gave chunklist bytes identical to `BaseSystem.848.chunklist` (3352 bytes, md5 `52d2cbfa85c7d437d2ad2cea2816e639`) and the first 1 MiB of the image identical to `BaseSystem.848.dmg`. (The `CH`/`AH` response fields are not the file hashes; do not compare them directly.)
- Fixed symlinks: `BaseSystem.dmg -> BaseSystem.848.dmg`, `BaseSystem.chunklist -> BaseSystem.848.chunklist`.

### Current direct-cache setup

- PC HTTP server: `RECOVERY_DIR=/home/cnw/g6/recovery-local <python3> scripts/local-recovery-server.py 8080`; PID in `/home/cnw/g6/recovery-local/server.pid`, output in `server-stdout.log`. It serves the verified 888,615,275-byte pair. Tested locally: chunklist md5 matches `BaseSystem.848.chunklist`; dmg range returns 206.
- Router DNS: backup of previous UCI config at `/home/cnw/g6/router/dhcp.uci.before-recovery-cache`. Only `oscdn.apple.com -> 192.168.10.1` is overridden (`dhcp.@dnsmasq[0].address`); `osrecovery.apple.com` is left real Apple (verified resolves to `17.156.129.133`). dnsmasq reloaded. Stale old tcpdump killed.
- Port 80 path: PC holds an SSH remote forward `ssh -N -R 192.168.10.1:80:127.0.0.1:8080 ... root@192.168.10.1` (PID in `tunnel.pid`, log `tunnel.log`). Router shows `192.168.10.1:80` listening via dropbear; tested HTTP through router: chunklist md5 and dmg 206 range both match local server.
- Mac flow: boot normally or hold Option+Command+R to reach the globe; connect to `timonpro` Wi-Fi if prompted; leave for ~27-30 minutes at the expected ~0.55 MB/s RecoveryOS rate. Do not interrupt; monitor `server-stdout.log` and G6/router logs.
- After RecoveryOS reaches the language/Utilities screen: open Utilities -> Terminal, run `diskutil list`; check whether the USB installer is visible; use `bless`/`asr`/diskutil from RecoveryOS (no TDM or ANS2 exploit needed).

### First retry result (21:04:57-21:19:45): stalled at ~78%, then -2003F

- Mac requested chunklist and dmg at 21:04:57 and received ~700,330,443 bytes of 888,615,275 (~78%), averaging ~0.79 MB/s, then stopped reading at ~21:19:45 (~14m48s after start).
- Server and SSH tunnel stayed ESTAB; router's dropbear TCP socket to `192.168.10.155` still had ~1.74 MB queued while the Wi-Fi station went inactive, and the Mac displayed `-2003F` without closing the TCP connection. This was a Mac-side RecoveryOS downloader/Wi-Fi stall-timeout, not server cache corruption or a router disconnect.
- Retry hardening: `local-recovery-server.py` now mirrors the reference project's response behavior: no `Content-Length` on multipart responses, leading CRLF before each boundary, 64 KiB paced writes, 4.5 MB/s rate cap (`RECOVERY_SPEED_MBPS`), Cache-Control no-cache, and explicit flush. Restarted at 21:27:55; chunklist and multipart range tests pass locally and through the router tunnel.
- Retry flow: reboot the Mac, enter Internet Recovery (`Option+Command+R`), connect `timonpro`; the old stalled TCP connection clears on reboot and server/tunnel/DNS remain ready.

### Recovery image/tools: can we read, verify, or modify them?

- Verified the cached 888,615,275-byte pair fully offline: `verify_chunklist` confirms the Apple RSA signature, all 85 chunks match the image, total size is exact, and a direct Apple fetch of product `093-10615` matched the chunklist bytes and first 1 MiB. The recovery payload is genuine and not corrupt.
- `-2003F` is raised during the pre-boot Internet Recovery download/network stage, before the BaseSystem recovery tools are loaded. The corrupt-tools theory is therefore unlikely; the issue is the downloader/Wi-Fi stall-timeout.
- Modifying `BaseSystem.dmg`/`BaseSystem.chunklist` on the server is possible on disk but normal Recovery verifies the Apple-signed chunklist and rejects modified content. Patching that verification or MacEFI/firmware would require a SecureROM/T2 custom flow (research-grade, not a quick fix).
- Fallback lever if the paced 888 MB retry stalls again: spoof `osrecovery.apple.com` locally and serve the already-signed 653,691,436-byte `BaseSystem` pair (63 chunks, 25% smaller) so the transfer finishes sooner; `local-recovery-server.py` already supports serving a different pair via its symlinks.

### Second run result (21:43:56-22:00:20) and 653 MB fallback

- The paced 888 MB retry started 21:43:56, reached ~520 MB (58.6%) and then the Mac disconnected; server logged `BrokenPipeError` at 22:00:20. Mac side stopped reading again, so the 888 MB path is still not surviving.
- Switched to the verified 653,691,436-byte Apple-signed pair (`/home/cnw/g6/macos12/recovery/BaseSystem.{dmg,chunklist}`, 63 chunks). Local server restarted 22:03:33 with `dmg=653691436 chunk=2560 speed=4.5MB/s`; router DNS now redirects both `osrecovery.apple.com` and `oscdn.apple.com` to 192.168.10.1 so the local server supplies the synthetic osrecovery response pointing at the smaller pair. Tests through the router tunnel pass: POST response 746 bytes, chunklist md5 `5dd98653f7ab9d8e77857a3ae375f94d` matches, dmg 206 total 653691436.
- Retry flow: reboot Mac, Option+Command+R, connect `timonpro`; expect ~25% less transfer; if it completes, language/Utilities screen. If it stalls again at the same wall-clock timeout, next move is Ethernet/adapter or a different recovery boot path rather than server tweaks.

### Final result and stop (22:09-22:38)

- The 653 MB fallback run reached **573,525,071 bytes / 653,691,436 (~87.7%)**, leaving ~80 MB, then the Mac aborted; server logged `BrokenPipeError` at 22:25:35 and the screen showed `-3002F` (progress bar visible behind the error overlay).
- Attempts exhausted: 888 MB runs stalled at ~78% and ~58%; 653 MB run stalled at ~88%. Further HTTP/server tweaks are not the bottleneck; the Mac-side pre-boot RecoveryOS downloader/Wi-Fi path is unreliable.
- Cleanup performed at 22:38:33: stopped local recovery server and SSH tunnel; removed router `dhcp.@dnsmasq[0].address` overrides and reloaded dnsmasq; verified `osrecovery.apple.com` resolves to `17.132.112.132` and `oscdn.apple.com` to real Apple Akamai addresses; no router port 80 or PC 8080 listeners remain.
- Conclusion: software-only remote recovery is a dead end on this hardware/network path. Only remaining plausible routes need different transport (USB-C Ethernet adapter/dedicated AP) or research-grade T2 firmware/NVRAM/ANS2 work; not continuing without one of those.

