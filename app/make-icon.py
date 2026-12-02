#!/usr/bin/env python3
"""Draw the LocalCoder icon: a blue rounded square with a white L and cursor.
Writes a 512x512 PNG. No dependencies."""
import struct, sys, zlib

W = H = 512
R = 100
BG = (37, 99, 235, 255)
WHITE = (255, 255, 255, 255)
CLEAR = (0, 0, 0, 0)

px = bytearray(W * H * 4)

def put(x, y, c):
    if 0 <= x < W and 0 <= y < H:
        i = (y * W + x) * 4
        px[i:i + 4] = bytes(c)

def in_rounded(x, y):
    if R <= x < W - R or R <= y < H - R:
        return True
    cx = R if x < R else W - R - 1
    cy = R if y < R else H - R - 1
    return (x - cx) ** 2 + (y - cy) ** 2 <= R * R

for y in range(H):
    for x in range(W):
        put(x, y, BG if in_rounded(x, y) else CLEAR)

def rect(x0, y0, x1, y1, c):
    for y in range(y0, y1):
        for x in range(x0, x1):
            put(x, y, c)

rect(150, 130, 200, 360, WHITE)   # stem of the L
rect(150, 310, 350, 360, WHITE)   # base of the L
rect(250, 200, 300, 240, WHITE)   # cursor block
rect(320, 200, 370, 240, WHITE)

raw = b"".join(b"\x00" + bytes(px[y * W * 4:(y + 1) * W * 4]) for y in range(H))

def chunk(tag, data):
    return (struct.pack(">I", len(data)) + tag + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff))

png = (b"\x89PNG\r\n\x1a\n"
       + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 6, 0, 0, 0))
       + chunk(b"IDAT", zlib.compress(raw, 9))
       + chunk(b"IEND", b""))

out = sys.argv[1] if len(sys.argv) > 1 else "icon.png"
with open(out, "wb") as fh:
    fh.write(png)
print(f"  icon: {out} ({len(png)} bytes)")
