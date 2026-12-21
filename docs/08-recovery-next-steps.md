# 08 — Recovery strategy and next steps

Status: analysis/plan. No new changes applied to the Mac or router in this step.

## What we know

- Mac: MacBook Air 2020 (`MacBookAir9,1`, A2179, Intel i3, T2, BridgeOS 11.0 / 24P6005).
- T2 exploit works: checkm8 → PongoOS → root SSH on T2; NVRAM policy writes are readable and
  `AppleSecureBootPolicy=%00`, `StartupManagerPolicy=%03` persist across reboot.
- With `StartupManagerPolicy=%03`, holding Option still skips the startup picker and goes straight
  to the globe / Internet Recovery. Either the USB stick is not being enumerated on the Intel
  USB-C side, or the policy alone is not enough in this path.
- DFU restore is not a macOS install. On Intel T2, DFU only restores BridgeOS/T2 firmware; ending at
  the globe after a restore is expected. It cannot load macOS over the USB-C cable by itself.
- Internet Recovery downloads Apple product `093-10615` `BaseSystem.dmg` (888,615,275 bytes) and
  `BaseSystem.chunklist`. Our local server saw the Mac request multi-range `206 multipart/byteranges`
  responses, but the connection broke after about 9 minutes (twice: 04:03→04:12 and 04:34→04:43),
  around 37–48% progress. Average throughput was roughly 0.5–0.6 MB/s.
- Independent corroboration: `theinizializer/mac-internet-recovery-cache` is a recovery cache
  project from the same machine model (`MacBookAir9,1`) and same image size (888,615,275 bytes).
  Their successful run transferred the whole image in **26 min 51 s** (~0.55 MB/s), reaching the
  Recovery language screen. They left `osrecovery.apple.com` pointed at Apple and redirected only
  `oscdn.apple.com` to the local cache; they used Ethernet uplink + a dedicated Wi-Fi AP with
  scanning suspended, and their server handles multi-range `206 multipart/byteranges` and
  non-contiguous resume. They note the earlier failure at 85% was not attributed to one proven
  cause; the successful run used a stable uplink, suspended scans and correct forwarding.
  Their repo ends at the Recovery language screen — full macOS installation was not completed there.

## Most likely cause of the slow download / fan ramping

1. **RecoveryOS Wi-Fi downloader is the throughput limiter**, not the router uplink (PC→router was
   measured at ~24 MB/s). The sustained ~0.55 MB/s and the independent 27-minute completion show
   the Mac's recovery Wi-Fi path is slow regardless of server disk speed.
2. **Our failures look like session stalls/timeouts, not gradual bandwidth loss.** Both our
   local-server runs broke almost exactly 9 minutes in via `BrokenPipeError`; the Mac then started a
   fresh `osrecovery` request. Likely contributors: Wi-Fi power-save / background scans, the
   router → reverse-SSH-tunnel path, and/or our spoofed `osrecovery` metadata (stale session/token)
   instead of letting the Mac get fresh metadata from Apple. The reference project changes all of
   these: direct server path, only `oscdn` redirected, fresh Apple metadata, scanning suspended.
3. **Fans are likely a consequence of recovery activity/heat, not proof of CPU throttling being the
   bottleneck.** RecoveryOS runs without normal macOS power-management/thermal daemons; CPU/T2/SSD
   work (TLS, writes, retries, UI) and charging heat the small Air, so the SMC spins the fan up.
   If CPU thermal throttling were capping throughput, the independent 27-minute run would not have
   finished. Still discriminate: test a clean direct cache server on the router Wi-Fi; if speed
   stays ~0.5 MB/s while the fan ramps but the transfer completes, thermals are not the blocker.
   If wired Ethernet or a dedicated AP changes speed/timeouts, the Wi-Fi/network path is the cause.
   A battery/charging problem is a secondary possibility; fans ramping while idle on the recovery
   screen (not downloading) would point there instead.

## Next logical steps

Ordered by expected payoff and risk:

### Track A — Local recovery cache done correctly (first; low risk, reversible)

1. Port/reuse the reference server behavior on the PC at `192.168.10.195:80`:
   - serve the exact local `BaseSystem.dmg` (888,615,275 bytes) and `BaseSystem.chunklist`;
   - support `Range` → `206 multipart/byteranges`, multiple/non-contiguous ranges, and resume;
   - avoid artificial caps below ~36 Mbps; keep the server up across client pauses;
   - log status/progress and a packet capture for diagnosis.
2. Router change: point **only** `oscdn.apple.com` to `192.168.10.195`; leave
   `osrecovery.apple.com` resolving normally to Apple. Do not use the reverse SSH tunnel; PC is on
   the same LAN. Keep the Mac on 5 GHz `timonpro` (non-DFS channel 40) or a dedicated AP SSID;
   check/disable AP background scanning; pause unrelated LAN traffic during the run.
3. Start Internet Recovery (Option-Command-R), choose the network, watch the server from the PC.
   Expected duration is ~27 minutes at ~0.55 MB/s. If it breaks at ~9 minutes again, capture the
   TCP state and server log; if possible use a USB-C Ethernet adapter on the Mac or a dedicated
   AP as the next variable.
4. Once RecoveryOS reaches the language/Utilities screen, **do not immediately reinstall macOS over
   Wi-Fi** (that would fetch the multi-GB installer and repeat the same problem). First open
   Terminal / Disk Utility:
   - check whether the USB installer (`macOS 12 Installer` / `MacOS 12 Installer` HFS+ volume) is
     visible and mountable;
   - if visible, bless/select it as the next startup volume (or use Startup Disk / `bless
     --setBoot --nextonly`) and reboot into the offline USB installer already built;
   - otherwise, record the exact USB visibility result: this separates "policy blocks startup
     manager" from "Intel USB-C hardware does not see the stick/adapter".
5. Install macOS 12.7.6 from the USB installer offline once it boots.

This track is attractive because a working RecoveryOS is a full macOS environment with `bless`,
`diskutil`, `nvram`, `asr`, and a real USB stack: it may let us select the existing USB installer
without ever needing the startup-manager picker or another 12 GB download.

### Track B — Exploit/USB boot path (fallback/parallel)

1. Re-enter DFU, re-root T2, and test the untried **host NVRAM write** path through
   `MacEFIUtil -w` instead of `nvram -m`; read back and verify after a cold reboot.
2. If Option still skips the picker, test explicit `efi-boot-device` / `efi-boot-device-data`
   (UEFI device path) or use RecoveryOS `bless` (Track A) to force the USB volume.
3. Rule out the simplest physical cause: confirm the adapter direction is **USB-C male into the Mac
   → USB-A female for the stick**, or use a direct USB-C flash drive. A wrong-way USB-A→USB-C
   adapter explains a stick that never appears.
4. Test **Target Disk Mode** on the Mac (Intel T2 boot mode; hold T or use the documented key
   combination) connected to the PC. If Linux enumerates the internal SSD, it may be possible to
   write/bless an installer partition on the internal disk from the PC and boot internally. Treat
   this as experimental and back up/detect the disk layout first; not yet validated on this unit.
5. Research-grade last resort: use PongoOS (T2) to load a patched/custom UEFI payload or boot
   path. Higher risk; only after A/B evidence.

## Answer: can the PC load macOS to the Mac by cable?

- **DFU/USB-C restore: no.** On Intel T2, DFU restores only T2/BridgeOS firmware; Apple
  Configurator/idevicerestore "restore" leaves an empty machine at the globe. There is no Apple
  silicon-style full-macOS IPSW for this Mac.
- **Target Disk Mode over USB-C/Thunderbolt: possible in principle, not confirmed here.** It would
  expose the internal SSD to the PC as a disk; Linux could then inspect/write an installer to the
  internal disk. Needs testing and is riskier than Track A.
- **Local network "cable" equivalent (most practical): PC as local recovery cache server + the Mac
  on wired Ethernet (USB-C adapter) or 5 GHz Wi-Fi.** This is the concrete way to serve the
  required Apple recovery bytes from the PC and avoids Apple's slow WAN path.
- PC can also act as a plain HTTP/ASR server if we later get into RecoveryOS, but first we need a
  booted RecoveryOS or external boot.

## Reference

- `theinizializer/mac-internet-recovery-cache` — MIT project documenting an A2179 T2 recovery with
  the same 888,615,275-byte image completing in 26 min 51 s using local `oscdn` cache, Ethernet
  uplink, dedicated AP, and range/multipart serving.
- IPSW.io, "T2 Intel Mac Firmware Restore: Revive, Restore & the Globe" — confirms DFU restore on
  T2 leaves the globe and does not install macOS.
