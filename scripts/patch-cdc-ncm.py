#!/usr/bin/env python3
"""Patch cdc_ncm.ko so Linux binds the Apple T2 NCM interface (05ac:8600).

The T2's NCM function has no interrupt/status endpoint. The stock cdc_ncm
driver sets FLAG_LINK_INTR in cdc_ncm_info.flags (0x3830), and its bind path
then rejects the interface with "failed to collect endpoints".

Clearing FLAG_LINK_INTR changes the flags from 0x3830 to 0x3230.

Tested against: Linux 7.3.5-zen1 cdc_ncm.ko (uncompressed module offset
0x5658, bytes 30 38 00 00 -> 30 32 00 00; the 0x38 byte sits at 0x5659).
Other kernels may place the value elsewhere; the script validates the
surrounding bytes and refuses to write if the expected flags field is not
found at the given offset.

Usage:
  sudo python3 patch-cdc-ncm.py \
    --module /run/booted-system/kernel-modules/lib/modules/$(uname -r)/kernel/drivers/net/usb/cdc_ncm.ko.xz \
    --out /tmp/cdc_ncm_patched.ko
"""
import argparse
import hashlib
import lzma
import pathlib
import sys


# File offset of the 32-bit little-endian flags field in the tested module.
DEFAULT_OFFSET = 0x5658
ORIGINAL_BYTES = b"\x30\x38\x00\x00"   # 0x3830: FLAG_LINK_INTR
PATCHED_BYTES = b"\x30\x32\x00\x00"    # 0x3230: no FLAG_LINK_INTR


def read_module(path: pathlib.Path) -> bytes:
    data = path.read_bytes()
    if path.suffix == ".xz" or data[:6] == b"\xfd7zXZ\x00":
        return lzma.decompress(data)
    return data


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--module", required=True, type=pathlib.Path)
    ap.add_argument("--out", required=True, type=pathlib.Path)
    ap.add_argument("--offset", type=lambda x: int(x, 0), default=DEFAULT_OFFSET)
    args = ap.parse_args()

    data = bytearray(read_module(args.module))
    off = args.offset
    got = bytes(data[off:off + 4])

    if got == PATCHED_BYTES:
        print(f"Already patched at {off:#x}: {got.hex()}")
    elif got == ORIGINAL_BYTES:
        data[off:off + 4] = PATCHED_BYTES
        print(f"Patched {off:#x}: {got.hex()} -> {PATCHED_BYTES.hex()}")
    else:
        print(
            f"Expected {ORIGINAL_BYTES.hex()} at {off:#x}, found {got.hex()}.\n"
            "This kernel/module differs. Locate cdc_ncm_info.flags in cdc_ncm.ko\n"
            "and rerun with --offset <decimal/hex offset> after checking the bytes.",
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
