#!/usr/bin/env python3
"""Render Beside's app icon as a PNG the Mac build turns into an icns."""

import math
import struct
import zlib
from pathlib import Path

SIZE = 1024


def sd_round_box(px, py, cx, cy, half_w, half_h, radius):
    dx = abs(px - cx) - (half_w - radius)
    dy = abs(py - cy) - (half_h - radius)
    outside = (max(dx, 0.0) ** 2 + max(dy, 0.0) ** 2) ** 0.5
    return min(max(dx, dy), 0.0) + outside - radius


def coverage(sd, feather=1.2):
    t = 0.5 - sd / (2 * feather)
    if t <= 0:
        return 0.0
    if t >= 1:
        return 1.0
    return t


def over(dst, src):
    sr, sg, sb, sa = src
    if sa <= 0:
        return dst
    dr, dg, db, da = dst
    sa_f = sa / 255
    da_f = da / 255
    out_a = sa_f + da_f * (1 - sa_f)
    if out_a <= 0:
        return (0, 0, 0, 0)

    def chan(s, d):
        return int(round((s * sa_f + d * da_f * (1 - sa_f)) / out_a))

    return (chan(sr, dr), chan(sg, dg), chan(sb, db), int(round(out_a * 255)))


def segment_distance(px, py, ax, ay, bx, by):
    dx, dy = bx - ax, by - ay
    t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)))
    return math.hypot(px - ax - t * dx, py - ay - t * dy)


# The mark, in the same 120-unit box as Logo in BesideApp.swift. The rounded square spans 82..942 px.
UNIT = 860 / 120
RAYS = [
    (60, 60, 60 + 20 * math.sin(a), 60 - 20 * math.cos(a))
    for a in (k * math.pi / 3 for k in range(6))
]


def pixel(x, y):
    px = x + 0.5
    py = y + 0.5
    ink = (36, 27, 22)
    cream = (243, 230, 216)
    copper = (176, 92, 48)
    color = (0, 0, 0, 0)
    bg = sd_round_box(px, py, SIZE / 2, SIZE / 2, 430, 430, 200)
    color = over(color, (*ink, int(255 * coverage(bg))))
    if bg > 0:
        return color
    ux = (px - 82) / UNIT
    uy = (py - 82) / UNIT
    ring = abs(math.hypot(ux - 60, uy - 60) - 34)
    color = over(color, (*cream, int(255 * coverage((ring - 2.5) * UNIT))))
    spark = min(segment_distance(ux, uy, *ray) for ray in RAYS)
    color = over(color, (*copper, int(255 * coverage((spark - 3.3) * UNIT))))
    return color


def write_png(path):
    raw = bytearray()
    for y in range(SIZE):
        raw.append(0)
        for x in range(SIZE):
            raw.extend(pixel(x, y))

    def chunk(tag, data):
        return (
            struct.pack(">I", len(data))
            + tag
            + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        )

    ihdr = struct.pack(">IIBBBBB", SIZE, SIZE, 8, 6, 0, 0, 0)
    png = (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        + chunk(b"IEND", b"")
    )
    Path(path).write_bytes(png)


if __name__ == "__main__":
    out = Path(__file__).resolve().parent.parent / "Resources" / "Icon.png"
    write_png(out)
    print(f"{out} {out.stat().st_size}")
