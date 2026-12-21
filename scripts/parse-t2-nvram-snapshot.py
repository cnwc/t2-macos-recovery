#!/usr/bin/env python3
"""Parse a T2 Mac NVRAM_NEW.snapshot ($VSS store) and inspect boot-policy values.

Pull the snapshot from a rooted T2:
  /private/var/db/NVRAM_NEW.snapshot

Usage:
  python3 parse-t2-nvram-snapshot.py NVRAM_NEW.snapshot
  python3 parse-t2-nvram-snapshot.py NVRAM_NEW.snapshot --all
"""
import argparse
import json
import sys
import uuid
from pathlib import Path

G_SEC = "94B73556-2197-4702-82A8-3E1337DAFBFB"
G_START = "5EEB160F-45FB-4CE9-B4E3-610359ABF6F8"

POLICY_KEYS = [
    f"{G_SEC}:AppleSecureBootPolicy",
    f"{G_SEC}:AppleSecureBootUefiPolicy",
    f"{G_SEC}:AppleSecureBootManagedPolicy",
    f"{G_SEC}:AppleSecureBootWindowsPolicy",
    f"{G_START}:StartupManagerPolicy",
    f"{G_START}:StartupManagerManagedPolicy",
]


def parse(path: Path):
    d = path.read_bytes()
    if d[:4] != b"$VSS":
        raise SystemExit(f"{path}: not a $VSS NVRAM snapshot (magic={d[:4]!r})")
    version = int.from_bytes(d[4:8], "little")
    capacity = int.from_bytes(d[8:12], "little")
    count = int.from_bytes(d[12:16], "little")
    off = 0x10
    entries = {}
    for _ in range(count):
        if off + 28 > len(d):
            raise SystemExit(f"truncated header at offset {off:#x}")
        attrs = int.from_bytes(d[off:off + 4], "little")
        namelen = int.from_bytes(d[off + 4:off + 8], "little")
        datalen = int.from_bytes(d[off + 8:off + 12], "little")
        guid = str(uuid.UUID(bytes_le=d[off + 12:off + 28])).upper()
        name = d[off + 28:off + 28 + namelen].decode("utf-16le", "replace").rstrip("\0")
        start = off + 28 + namelen
        data = d[start:start + datalen]
        entries[f"{guid}:{name}"] = {
            "attrs": attrs,
            "namelen": namelen,
            "datalen": datalen,
            "data": data,
        }
        off = start + datalen
    return {"version": version, "capacity": capacity, "count": count, "entries": entries, "end": off, "size": len(d)}


def fmt(data: bytes) -> str:
    if len(data) == 1:
        return f"%{data[0]:02X}"
    return data[:80].hex() + ("..." if len(data) > 80 else "")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("snapshot", type=Path)
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--json", action="store_true")
    args = ap.parse_args()

    s = parse(args.snapshot)
    if args.json:
        print(json.dumps({
            "version": s["version"], "capacity": s["capacity"], "count": s["count"],
            "size": s["size"], "end": s["end"],
            "entries": [
                {"name": k, "data_hex": v["data"].hex(), "data_len": v["datalen"]}
                for k, v in s["entries"].items()
            ],
        }, indent=2))
        return 0

    print(f"magic=$VSS version={s['version']} capacity={s['capacity']} entries={s['count']} size={s['size']} parsed_end={s['end']:#x}")
    for key in POLICY_KEYS:
        if key in s["entries"]:
            e = s["entries"][key]
            print(f"  {key} = {fmt(e['data'])} (len={e['datalen']})")
        else:
            print(f"  {key} = <absent>")
    if args.all:
        print("\nAll entries:")
        for key, e in s["entries"].items():
            print(f"  {key} len={e['datalen']} data={fmt(e['data'])}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
