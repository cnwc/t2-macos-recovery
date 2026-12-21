#!/usr/bin/env python3
"""Sanitized local spoof of Apple Internet Recovery endpoints for T2 Mac experiments.

Expects a recovery directory (default: ./recovery-local, or $RECOVERY_DIR) with:
  BaseSystem.dmg
  BaseSystem.chunklist
  osrecovery-response.txt   # raw POST response body captured from a real request

Do NOT commit the real response/token or a real Apple session cookie.

Usage:
  RECOVERY_DIR=/path/to/recovery-local python3 local-recovery-server.py 8080
"""
import http.server
import os
import socketserver
import sys
import time
from pathlib import Path

BASE = Path(os.environ.get("RECOVERY_DIR", Path(__file__).resolve().parent / "recovery-local"))
CHUNKLIST = BASE / "BaseSystem.chunklist"
DMG = BASE / "BaseSystem.dmg"
OSR_RESPONSE = BASE / "osrecovery-response.txt"
LOG = BASE / "server.log"
BOUNDARY = "9B89A7DEB24B8B0B"

if not DMG.is_file() or not CHUNKLIST.is_file() or not OSR_RESPONSE.is_file():
    raise SystemExit(
        f"Missing recovery files in {BASE}: need BaseSystem.dmg, "
        "BaseSystem.chunklist, osrecovery-response.txt"
    )

_DMG_SIZE = DMG.stat().st_size
_CHUNK_SIZE = CHUNKLIST.stat().st_size
_OSR_BODY = OSR_RESPONSE.read_bytes()


def log(msg: str) -> None:
    line = "%s %s\n" % (time.strftime("%Y-%m-%d %H:%M:%S"), msg)
    sys.stdout.write(line)
    sys.stdout.flush()


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "Apple"
    sys_version = ""

    def log_message(self, fmt, *args):
        log("%s %s" % (self.client_address[0], fmt % args))

    def _headers(self, status, headers):
        self.send_response(status)
        for k, v in headers:
            self.send_header(k, v)
        self.send_header("Connection", "close")
        self.end_headers()

    def _send_body(self, status, headers, body):
        self._headers(status, headers + [("Content-Length", str(len(body)))])
        if self.command != "HEAD":
            self.wfile.write(body)

    def have_body(self):
        try:
            return int(self.headers.get("Content-Length", "0") or "0")
        except ValueError:
            return 0

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        host = (self.headers.get("Host") or "").lower()
        log("GET host=%s path=%s range=%s" % (host, path[:140], (self.headers.get("Range") or "")[:80]))

        if path == "/":
            headers = [
                ("Server", "Apple"),
                ("Date", self.date_time_string()),
                ("Content-Type", "text/plain;charset=us-ascii"),
                ("Set-Cookie", "session=RECOVERY_SESSION_PLACEHOLDER; Domain=osrecovery.apple.com; Path=/; HttpOnly"),
                ("Strict-Transport-Security", "max-age=31536000; includeSubdomains"),
                ("X-Frame-Options", "SAMEORIGIN"),
                ("X-Content-Type-Options", "nosniff"),
            ]
            self._send_body(200, headers, b"")
            return

        if path.endswith("BaseSystem.chunklist"):
            body = CHUNKLIST.read_bytes()
            headers = [
                ("Server", "dlb/1.0.2"),
                ("Content-Type", "text/plain"),
                ("Accept-Ranges", "bytes"),
                ("X-Apple-MS-Content-Length", str(len(body))),
                ("X-iCloud-Content-Length", str(len(body))),
            ]
            self._send_body(200, headers, body)
            return

        if path.endswith("BaseSystem.dmg"):
            self.serve_dmg()
            return

        self._send_body(404, [("Content-Type", "text/plain")], b"not found")

    def do_POST(self):
        path = self.path.split("?", 1)[0]
        n = self.have_body()
        body = self.rfile.read(n) if n > 0 else b""
        log("POST path=%s body=%s" % (path[:100], body.decode("latin1")[:400].replace("\n", "\\n")))
        if path.startswith("/InstallationPayload/RecoveryImage"):
            headers = [
                ("Server", "Apple"),
                ("Date", self.date_time_string()),
                ("Content-Type", "text/plain;charset=us-ascii"),
                ("Strict-Transport-Security", "max-age=31536000; includeSubdomains"),
                ("X-Frame-Options", "SAMEORIGIN"),
                ("X-Content-Type-Options", "nosniff"),
            ]
            self._send_body(200, headers, _OSR_BODY)
            return
        self._send_body(404, [("Content-Type", "text/plain")], b"not found")

    def do_HEAD(self):
        self.do_GET()

    def serve_dmg(self):
        size = _DMG_SIZE
        rh = self.headers.get("Range")
        if not rh:
            headers = [
                ("Server", "dlb/1.0.2"),
                ("Content-Type", "application/octet-stream"),
                ("Accept-Ranges", "bytes"),
                ("X-Apple-MS-Content-Length", str(size)),
                ("X-iCloud-Content-Length", str(size)),
                ("Content-Length", str(size)),
            ]
            self._headers(200, headers)
            if self.command == "HEAD":
                return
            self.copy_range(0, size - 1)
            return

        ranges = []
        for part in rh.split("=", 1)[-1].split(","):
            part = part.strip()
            if not part or "-" not in part:
                continue
            a, b = part.split("-", 1)
            if a == "":
                length = int(b or "0")
                if length <= 0:
                    continue
                s = max(0, size - length)
                e = size - 1
            else:
                s = int(a)
                e = int(b) if b else size - 1
                if s >= size:
                    continue
                if e >= size:
                    e = size - 1
            if e < s:
                continue
            ranges.append((s, e))

        if not ranges:
            headers = [
                ("Server", "dlb/1.0.2"),
                ("Content-Type", "application/octet-stream"),
                ("Accept-Ranges", "bytes"),
                ("Content-Length", str(size)),
            ]
            self._headers(200, headers)
            if self.command != "HEAD":
                self.copy_range(0, size - 1)
            return

        if len(ranges) == 1:
            s, e = ranges[0]
            length = e - s + 1
            headers = [
                ("Server", "dlb/1.0.2"),
                ("Content-Type", "application/octet-stream"),
                ("Content-Range", "bytes %d-%d/%d" % (s, e, size)),
                ("Content-Length", str(length)),
                ("Accept-Ranges", "bytes"),
                ("X-Apple-MS-Content-Length", str(size)),
            ]
            self._headers(206, headers)
            if self.command != "HEAD":
                self.copy_range(s, e)
            return

        parts = []
        total = 0
        for s, e in ranges:
            head = ("--%s\r\nContent-Type: application/octet-stream\r\nContent-Range: bytes %d-%d/%d\r\n\r\n" % (BOUNDARY, s, e, size)).encode()
            parts.append((head, s, e))
            total += len(head) + (e - s + 1) + 2
        tail = ("--%s--\r\n" % BOUNDARY).encode()
        total += len(tail)

        headers = [
            ("Server", "dlb/1.0.2"),
            ("X-Apple-MS-Content-Length", str(size)),
            ("X-iCloud-Content-Length", str(size)),
            ("Accept-Ranges", "bytes"),
            ("Content-Type", "multipart/byteranges; boundary=%s" % BOUNDARY),
            ("Content-Length", str(total)),
        ]
        self._headers(206, headers)
        if self.command == "HEAD":
            return
        try:
            with open(DMG, "rb") as fh:
                for head, s, e in parts:
                    self.wfile.write(head)
                    fh.seek(s)
                    left = e - s + 1
                    while left > 0:
                        chunk = fh.read(min(1024 * 1024, left))
                        if not chunk:
                            break
                        self.wfile.write(chunk)
                        left -= len(chunk)
                    self.wfile.write(b"\r\n")
                self.wfile.write(tail)
        except (BrokenPipeError, ConnectionResetError) as exc:
            log("client disconnected during dmg: %r" % (exc,))

    def copy_range(self, s, e):
        try:
            with open(DMG, "rb") as fh:
                fh.seek(s)
                left = e - s + 1
                while left > 0:
                    chunk = fh.read(min(1024 * 1024, left))
                    if not chunk:
                        break
                    self.wfile.write(chunk)
                    left -= len(chunk)
        except (BrokenPipeError, ConnectionResetError) as exc:
            log("client disconnected during range: %r" % (exc,))


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8080
    BASE.mkdir(parents=True, exist_ok=True)
    open(LOG, "a").close()
    log("starting local recovery server on 0.0.0.0:%d dmg=%d chunk=%d osrbody=%d" % (port, _DMG_SIZE, _CHUNK_SIZE, len(_OSR_BODY)))
    srv = Server(("0.0.0.0", port), Handler)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
