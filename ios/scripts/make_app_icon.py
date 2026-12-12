"""앱 아이콘(1024x1024, 불투명 PNG)을 외부 의존성 없이 생성한다.

  python3 ios/scripts/make_app_icon.py ios/TrendBoard/Assets.xcassets/AppIcon.appiconset/AppIcon.png
"""

import math
import struct
import sys
import zlib

SIZE = 1024
TOP = (94, 97, 230)      # 인디고
BOTTOM = (59, 130, 246)  # 블루
BARS = [  # (x, 높이, 불투명도)
    (177, 230, 0.55),
    (357, 330, 0.70),
    (537, 430, 0.85),
    (717, 560, 1.00),
]
BAR_W, BAR_R, BASE_Y = 130, 34, 800


def rounded_rect_sdf(px, py, cx, cy, hw, hh, r):
    dx = abs(px - cx) - (hw - r)
    dy = abs(py - cy) - (hh - r)
    ox, oy = max(dx, 0.0), max(dy, 0.0)
    return math.hypot(ox, oy) + min(max(dx, dy), 0.0) - r


def pixel(x, y):
    t = (x + y) / (2 * SIZE)
    col = [TOP[i] + (BOTTOM[i] - TOP[i]) * t for i in range(3)]
    px, py = x + 0.5, y + 0.5
    for bx, h, a in BARS:
        cx, cy = bx + BAR_W / 2, BASE_Y - h / 2
        if abs(px - cx) > BAR_W / 2 + 1 or abs(py - cy) > h / 2 + 1:
            continue
        d = rounded_rect_sdf(px, py, cx, cy, BAR_W / 2, h / 2, BAR_R)
        cov = min(max(0.5 - d, 0.0), 1.0) * a
        if cov > 0:
            col = [c + (255 - c) * cov for c in col]
    return bytes(int(round(c)) for c in col)


def main(out):
    rows = bytearray()
    for y in range(SIZE):
        rows.append(0)
        for x in range(SIZE):
            rows += pixel(x, y)

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(rows), 9)) + chunk(b"IEND", b"")
    with open(out, "wb") as f:
        f.write(png)


if __name__ == "__main__":
    main(sys.argv[1])
