#!/usr/bin/env python3
"""Patch cdc_ncm.ko so Linux binds the Apple T2 NCM interface (05ac:8600).

The T2's NCM function has no interrupt/status endpoint. The stock cdc_ncm
driver sets FLAG_LINK_INTR in cdc_ncm_info.flags (0x3830), and its bind path
then rejects the interface with "failed to collect endpoints".

Clearing FLAG_LINK_INTR changes the 32-bit flags field from 0x3830 to 0x3230
(bytes 30 38 00 00 -> 30 32 00 00).

The offset moves between kernel builds, so by default the script locates the
single 0x3830 pattern inside the ELF .rodata section (where cdc_ncm_info lives)
instead of hard-coding one number. Pass --offset to override after checking a
different build manually; the exact bytes are validated before writing.

Usage:
  python3 patch-cdc-ncm.py \
    --module /run/booted-system/kernel-modules/lib/modules/$(uname -r)/kernel/drivers/net/usb/cdc_ncm.ko.xz \
    --out /tmp/cdc_ncm_patched.ko
"""
import argparse
import hashlib
import lzma
import pathlib
import struct
import sys

ORIGINAL_BYTES = b"\x30\x38\x00\x00"   # 0x3830: FLAG_LINK_INTR
PATCHED_BYTES = b"\x30\x32\x00\x00"    # 0x3230: no FLAG_LINK_INTR


def read_module(path: pathlib.Path) -> bytes:
    data = path.read_bytes()
    if path.suffix == ".xz" or data[:6] == b"\xfd7zXZ\x00":
        return lzma.decompress(data)
    return data


def elf_rodata(data: bytes):
    """Return (offset, size) of the ELF64 little-endian .rodata section."""
    if data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 1:
        return None
    e_shoff = struct.unpack_from("<Q", data, 0x28)[0]
    e_shentsize = struct.unpack_from("<H", data, 0x3A)[0]
    e_shnum = struct.unpack_from("<H", data, 0x3C)[0]
    e_shstrndx = struct.unpack_from("<H", data, 0x3E)[0]
    if not e_shoff or not e_shnum or e_shstrndx >= e_shnum:
        return None

    def section(i):
        off = e_shoff + i * e_shentsize
        name, _typ, _flags, _addr, s_off, s_size = struct.unpack_from(
            "<IIQQQQ", data, off
        )
        return name, s_off, s_size

    _, str_off, str_size = section(e_shstrndx)
    strtab = data[str_off:str_off + str_size]
    for i in range(e_shnum):
        name_off, s_off, s_size = section(i)
        end = strtab.find(b"\0", name_off)
        name = strtab[name_off:end if end >= 0 else None]
        if name == b".rodata":
            return s_off, s_size
    return None


def find_flags_offset(data: bytes) -> int:
    ro = elf_rodata(data)
    if not ro:
        raise RuntimeError("cannot locate ELF .rodata; pass --offset explicitly")
    start, size = ro
    section = data[start:start + size]
    hits = []
    pos = 0
    while True:
        i = section.find(ORIGINAL_BYTES, pos)
        if i < 0:
            break
        hits.append(start + i)
        pos = i + 1
    if len(hits) == 1:
        return hits[0]
    if not hits:
        p = section.find(PATCHED_BYTES)
        if p >= 0:
            return start + p
        raise RuntimeError("0x3830 pattern not found in .rodata; pass --offset explicitly")
    raise RuntimeError(
        "multiple 0x3830 patterns in .rodata at "
        + ", ".join(f"{h:#x}" for h in hits)
        + "; pass --offset explicitly"
    )


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--module", required=True, type=pathlib.Path)
    ap.add_argument("--out", required=True, type=pathlib.Path)
    ap.add_argument("--offset", type=lambda x: int(x, 0), default=None)
    args = ap.parse_args()

    data = bytearray(read_module(args.module))
    try:
        off = args.offset if args.offset is not None else find_flags_offset(data)
    except RuntimeError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    got = bytes(data[off:off + 4])
    if got == PATCHED_BYTES:
        print(f"Already patched at {off:#x}: {got.hex()}")
    elif got == ORIGINAL_BYTES:
        data[off:off + 4] = PATCHED_BYTES
        print(f"Patched {off:#x}: {got.hex()} -> {PATCHED_BYTES.hex()}")
    else:
        print(
            f"Expected {ORIGINAL_BYTES.hex()} at {off:#x}, found {got.hex()}.\n"
            "Pass --offset explicitly after checking cdc_ncm_info.flags in this build.",
            file=sys.stderr,
        )
        return 1

    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_bytes(data)
    print(f"Wrote {args.out} ({len(data)} bytes)")
    print("sha256:", hashlib.sha256(data).hexdigest())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
