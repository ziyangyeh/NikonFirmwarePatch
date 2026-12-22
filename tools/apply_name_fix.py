#!/usr/bin/env python3
"""Patch a built NFP Z8 C3.11 package so the device name ignores config 0x4D5.

The four firmware branches that choose HHHH instead of the normal strings when
config byte 0x4D5 is nonzero are changed to unconditional branches to the normal
path. No configuration, NVRAM, region, Wi-Fi or calibration data is touched.

Usage:
  python tools/apply_name_fix.py INPUT.bin OUTPUT.bin
"""
import argparse
import binascii
import hashlib
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT))

from patches.z8prores.package import Package

BASE = 0x40160000
EG_SIZE = 81807711
# (pc, normal-path target, original cbz word)
SITES = (
    (0x4035B5B8, 0x4035B5E0, 0x34000140),
    (0x4072B8E0, 0x4072B908, 0x34000140),
    (0x407369A8, 0x40736CE0, 0x340019C0),
    (0x40751188, 0x407511A0, 0x340000C0),
)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("input", type=Path)
    ap.add_argument("output", type=Path)
    a = ap.parse_args()

    if a.output.exists():
        raise SystemExit(f"output already exists: {a.output}")
    if a.output.resolve() == a.input.resolve():
        raise SystemExit("output must differ from input")
    data = a.input.read_bytes()
    pkg = Package(data)
    eg = bytearray(pkg.eg)
    if len(eg) != EG_SIZE or binascii.crc_hqx(eg, 0) != 0:
        raise SystemExit("input EG length/CRC mismatch")
    changed = []
    for pc, target, old in SITES:
        off = pc - BASE
        current = struct.unpack_from("<I", eg, off)[0]
        if current != old:
            raise SystemExit(
                f"unexpected instruction at {pc:#x}: {current:#010x} (expected {old:#010x})"
            )
        imm = ((target - pc) >> 2) & 0x03FFFFFF
        new = 0x14000000 | imm
        struct.pack_into("<I", eg, off, new)
        changed.append(dict(pc=hex(pc), old=f"{old:#010x}", new=f"{new:#010x}"))
    eg[-2:] = binascii.crc_hqx(eg[:-2], 0).to_bytes(2, "big")
    if binascii.crc_hqx(eg, 0) != 0:
        raise SystemExit("patched EG CRC mismatch")
    module_name = pkg.modules[2]["name"]
    packet, checked = pkg.replace_eg(bytes(eg), module_name)
    if checked.eg != bytes(eg):
        raise SystemExit("round-trip mismatch")
    a.output.parent.mkdir(parents=True, exist_ok=True)
    with a.output.open("xb") as f:
        f.write(packet)
    print(
        {
            "input": str(a.input),
            "input_sha256": sha(data),
            "output": str(a.output),
            "output_sha256": sha(packet),
            "module": module_name,
            "changed": changed,
        }
    )


if __name__ == "__main__":
    main()
