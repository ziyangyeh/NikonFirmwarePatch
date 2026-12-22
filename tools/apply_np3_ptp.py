#!/usr/bin/env python3
"""Add an NP3 (Flexible Color) write request to PTP 0x90CD on Z8 C 3.11.

Takes the stock package, an NFP build or a name-fixed NFP build and writes a new
package. SetPicCtrlData with param2 = 2 then takes a complete NP3 file and
saves it to C1-C9 the way the camera's own "Copy to camera" menu does. The
protocol is in docs/np3-ptp.md.

Needs clang. No configuration, NVRAM, region or calibration data is touched.

Usage:
  python tools/apply_np3_ptp.py INPUT.bin OUTPUT.bin [--eg-output MAIN.bi]
"""
import argparse
import binascii
import json
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT))

from patches.z8prores.package import Package, require, sha
from patches.z8patch.asm import link_elf

BASE = 0x40160000
EG_SIZE = 81807711
SOURCE = ROOT / 'patches/z8np3/src/hooks.S'
ASM_FLAGS = ['-target', 'aarch64-none-elf', '-x', 'assembler-with-cpp']
# Code area: above the highest NFP feature area (text ends at 0x40BA3000).
CAVE, CAVE_END = 0x40BB0000, 0x40BB1000
# The boot code copies text up to this boundary: "movz x8" / "movk x8, lsl 16".
LOADER = 0x41184D8C
# pc -> (original word, hook, branch-and-link)
SITES = {
    0x407F1DC8: (None, 'np3_count', True),          # bl 0x4034aed8 (parameter count)
    0x407F1E10: (0xB9401268, 'np3_param2', True),   # ldr w8, [x19, #0x10]
    0x407F1EE4: (None, 'np3_stage', True),          # bl 0x407defe4 (movie)
    0x407F1F0C: (None, 'np3_stage', True),          # bl 0x407defe4 (photo)
    0x410ADCA8: (None, 'np3_stream', True),         # bl 0x410ae940 (parser)
    0x407F25D8: (0xA9BC63F9, 'np3_execute', False), # stp x25, x24, [sp, #-0x40]!
}
CALL_TARGETS = {0x407F1DC8: 0x4034AED8, 0x407F1EE4: 0x407DEFE4, 0x407F1F0C: 0x407DEFE4, 0x410ADCA8: 0x410AE940}


def branch(pc, target, link):
    delta = target - pc
    require(delta % 4 == 0 and -(1 << 27) <= delta < 1 << 27, 'Branch out of range')
    return (0x94000000 if link else 0x14000000) | ((delta >> 2) & 0x03FFFFFF)


def compile_hooks(compiler):
    with tempfile.TemporaryDirectory(prefix='nikon-np3-') as folder:
        obj = Path(folder) / 'hooks.o'
        result = subprocess.run([compiler, *ASM_FLAGS, '-c', str(SOURCE), '-o', str(obj)],
                                capture_output=True, text=True)
        require(result.returncode == 0, 'Compiler failed: ' + result.stderr[-5000:])
        code, entries, _ = link_elf(obj.read_bytes(), CAVE)
    require(CAVE + len(code) <= CAVE_END, 'Hooks exceed their area')
    return code, entries


def patch_eg(eg, compiler='clang'):
    require(len(eg) == EG_SIZE and binascii.crc_hqx(eg, 0) == 0, 'Input EG length/CRC mismatch')
    code, entries = compile_hooks(compiler)
    out = bytearray(eg)
    changed = []

    def put(pc, new, why):
        off = pc - BASE
        changed.append(dict(pc=hex(pc), bytes=len(new), purpose=why))
        out[off:off + len(new)] = new

    off = CAVE - BASE
    require(not any(eg[off:CAVE_END - BASE]), 'Code area is not empty (already patched?)')
    put(CAVE, code, 'NP3 hooks')
    for pc, (old, hook, link) in SITES.items():
        if old is None:
            old = branch(pc, CALL_TARGETS[pc], True)
        current = struct.unpack_from('<I', eg, pc - BASE)[0]
        require(current == old, f'Unexpected instruction at {pc:#x}: {current:#010x} (expected {old:#010x})')
        put(pc, struct.pack('<I', branch(pc, entries[hook], link)), hook)

    # Extend the boot-time text copy so that the hooks are loaded.
    low, high = struct.unpack_from('<II', eg, LOADER - BASE)
    require(low & 0xFFE0001F == 0xD2800008 and high & 0xFFE0001F == 0xF2A00008, 'Unexpected text loader')
    end = ((low >> 5) & 0xFFFF) | (((high >> 5) & 0xFFFF) << 16)
    require(0x408BF8F0 <= end <= 0x40C00000, 'Unexpected text copy boundary')
    if end < CAVE_END:
        put(LOADER, struct.pack('<II', 0xD2800008 | ((CAVE_END & 0xFFFF) << 5),
                                0xF2A00008 | ((CAVE_END >> 16) << 5)), 'text copy boundary')

    out[-2:] = binascii.crc_hqx(out[:-2], 0).to_bytes(2, 'big')
    require(binascii.crc_hqx(out, 0) == 0, 'Patched EG CRC mismatch')
    return bytes(out), changed


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('input', type=Path)
    ap.add_argument('output', type=Path)
    ap.add_argument('--eg-output', type=Path, help='also write the patched main program (for emulator tests)')
    ap.add_argument('--compiler', default='clang')
    a = ap.parse_args()

    for path in (a.output, a.eg_output):
        require(path is None or not path.exists(), f'output already exists: {path}')
    data = a.input.read_bytes()
    pkg = Package(data)
    eg, changed = patch_eg(pkg.eg, a.compiler)
    module_name = pkg.modules[2]['name']
    packet, _ = pkg.replace_eg(eg, module_name)
    for path, content in ((a.output, packet), (a.eg_output, eg)):
        if path is None:
            continue
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open('xb') as f:
            f.write(content)
    print(json.dumps(dict(input_sha256=sha(data), output=str(a.output), output_sha256=sha(packet),
                          eg_sha256=sha(eg), module=module_name, changed=changed), indent=2))


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError) as e:
        raise SystemExit('ERROR: ' + str(e))
