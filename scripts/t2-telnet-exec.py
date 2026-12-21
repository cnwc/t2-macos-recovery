#!/usr/bin/env python3
"""Execute a command or script on the T2's palera1n telnetd (port 46).

Used as a fallback when palera1n's built-in dropbear is unavailable: palera1n
`-T` starts an unauthenticated telnet shell on the T2 USB NCM link-local IPv6
address. This helper negotiates the Telnet options the daemon offers, sends the
script, and prints the shell output.

Example:
  t2-telnet-exec.py --addr fe80::... --iface enp4s0u1i1 <<'EOS'
  id
  /cores/binpack/bin/launchctl load /private/var/g6-persist/com.g6.dropbear.plist
  EOS
"""
import argparse
import re
import socket
import sys
import time


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--addr", required=True, help="T2 IPv6 link-local address")
    ap.add_argument("--iface", required=True, help="host interface name")
    ap.add_argument("--port", type=int, default=46)
    ap.add_argument("--timeout", type=float, default=8.0)
    ap.add_argument("-c", "--command", help="command string (default: stdin)")
    args = ap.parse_args()

    scope = socket.if_nametoindex(args.iface)
    sock = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
    sock.settimeout(3.0)
    sock.connect((args.addr, args.port, 0, scope))

    def read_for(seconds: float) -> bytes:
        end = time.time() + seconds
        out = b""
        while time.time() < end:
            sock.settimeout(max(0.05, end - time.time()))
            try:
                chunk = sock.recv(65536)
            except socket.timeout:
                break
            if not chunk:
                break
            out += chunk
        return out

    # Answer offered Telnet options with WONT/DONT until the shell prompt appears.
    for _ in range(8):
        chunk = read_for(0.8)
        replies = bytearray()
        i = 0
        while i + 2 < len(chunk):
            if chunk[i] == 0xFF and chunk[i + 1] in (0xFD, 0xFE, 0xFB, 0xFC):
                opt = chunk[i + 2]
                if chunk[i + 1] == 0xFD:      # DO -> WONT
                    replies += bytes([0xFF, 0xFC, opt])
                elif chunk[i + 1] == 0xFB:    # WILL -> DONT
                    replies += bytes([0xFF, 0xFE, opt])
                i += 3
            else:
                i += 1
        if replies:
            sock.sendall(bytes(replies))
            time.sleep(0.2)
        if b"# " in chunk or b"$ " in chunk:
            break

    script = args.command if args.command is not None else sys.stdin.read()
    marker = "__T2_TELNET_DONE__"
    payload = script.replace("\r\n", "\n").rstrip("\n") + f"\necho {marker}\n"
    sock.sendall(payload.replace("\n", "\r\n").encode())

    out = b""
    deadline = time.time() + args.timeout
    while time.time() < deadline:
        sock.settimeout(max(0.1, deadline - time.time()))
        try:
            chunk = sock.recv(65536)
        except socket.timeout:
            break
        if not chunk:
            break
        out += chunk
        if marker.encode() in out:
            break
    sock.close()

    out = re.sub(rb"\xff[\xfb-\xfe].", b"", out).replace(b"\x00", b"")
    sys.stdout.buffer.write(out)
    if marker.encode() not in out:
        print("\nt2-telnet-exec: command marker not seen", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
