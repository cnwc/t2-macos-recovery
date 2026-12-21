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
