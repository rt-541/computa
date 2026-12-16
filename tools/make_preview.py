#!/usr/bin/env python3
"""Writes a 256x256 placeholder preview.png (zones as coloured tiles) with zlib/struct only, no PIL.
Usage: python3 -I tools/make_preview.py [out.png]"""
import struct
import sys
import zlib

SIZE = 256
BG = (28, 32, 38)
TILES = [(70, 130, 180), (190, 120, 60), (110, 160, 90), (170, 90, 130)]


def pixel(x, y):
    # 2x2 grid of zone tiles with a 12px margin and 8px gutter
    cell = (SIZE - 24 - 8) // 2
    for i, colour in enumerate(TILES):
        cx = 12 + (i % 2) * (cell + 8)
        cy = 12 + (i // 2) * (cell + 8)
        if cx <= x < cx + cell and cy <= y < cy + cell:
            return colour
    return BG


def chunk(tag, data):
    body = tag + data
    return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "preview.png"
    raw = bytearray()
    for y in range(SIZE):
        raw.append(0)
        for x in range(SIZE):
            raw.extend(pixel(x, y))
    png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))
    with open(out, "wb") as f:
        f.write(png)


if __name__ == "__main__":
    main()
