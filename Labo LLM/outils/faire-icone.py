"""Genere ui/icone.ico et ui/icone.png (degrade indigo -> turquoise, trois barres de classement) sans dependance."""
import struct
import zlib
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "ui"


def png(size):
    a, b = (124, 140, 255), (94, 224, 193)
    r = size * 0.22
    bars = [(0.22, 0.58), (0.42, 0.34), (0.62, 0.46)]   # (x gauche, hauteur relative depuis le bas)
    bw, base = 0.16, 0.80
    rows = []
    for y in range(size):
        row = bytearray([0])
        for x in range(size):
            # coins arrondis
            cx = min(max(x + 0.5, r), size - r)
            cy = min(max(y + 0.5, r), size - r)
            d = ((x + 0.5 - cx) ** 2 + (y + 0.5 - cy) ** 2) ** 0.5
            alpha = max(0.0, min(1.0, r - d + 0.5))
            t = (x + y) / (2 * size)
            col = [int(a[i] + (b[i] - a[i]) * t) for i in range(3)]
            fx, fy = (x + 0.5) / size, (y + 0.5) / size
            for bx, hgt in bars:
                if bx <= fx <= bx + bw and base - hgt <= fy <= base:
                    col = [16, 18, 28]
            if 0.16 <= fx <= 0.84 and base <= fy <= base + 0.045:
                col = [16, 18, 28]
            row += bytes(col + [int(255 * alpha)])
        rows.append(bytes(row))
    raw = b"".join(rows)

    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)) +
            chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def ico(sizes=(16, 24, 32, 48, 64, 128, 256)):
    imgs = [png(s) for s in sizes]
    head = struct.pack("<HHH", 0, 1, len(imgs))
    off = 6 + 16 * len(imgs)
    dirs = b""
    for s, data in zip(sizes, imgs):
        dirs += struct.pack("<BBBBHHII", s % 256, s % 256, 0, 0, 1, 32, len(data), off)
        off += len(data)
    return head + dirs + b"".join(imgs)


if __name__ == "__main__":
    (OUT / "icone.ico").write_bytes(ico())
    (OUT / "icone.png").write_bytes(png(192))
    print("ok")
