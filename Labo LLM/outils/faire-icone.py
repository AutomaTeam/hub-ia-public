"""Genere les icones, sans dependance : le signe >_ du Hub (fenetre, Bureau, telephone) et les trois barres du Labo.
Couleurs : hub/couleurs.json."""
import json
import struct
import zlib
from pathlib import Path

BASE = Path(__file__).resolve().parent.parent.parent
UI, QWEN = BASE / "Labo LLM" / "ui", BASE / "Qwen pour Claude"
NOMS = json.loads((QWEN / "hub" / "couleurs.json").read_text(encoding="utf-8"))
FOND, BORD, MENTHE = (tuple(int(NOMS[n][i:i + 2], 16) for i in (1, 3, 5)) for n in ("Fond", "Bord", "Menthe"))
SIGNE = [((.25, .30), (.46, .51)), ((.46, .51), (.25, .72)), ((.55, .72), (.77, .72))]      # traits, bouts ronds
BARRES = [((.30, .72), (.30, .32)), ((.50, .72), (.50, .54)), ((.70, .72), (.70, .42))]


def distance(x, y, a, b):
    dx, dy = b[0] - a[0], b[1] - a[1]
    t = max(0, min(1, ((x - a[0]) * dx + (y - a[1]) * dy) / (dx * dx + dy * dy)))
    return ((x - a[0] - t * dx) ** 2 + (y - a[1] - t * dy) ** 2) ** .5


def png(size, traits, plein=False):
    """plein : sans coins arrondis ni bord (le telephone arrondit lui-meme)."""
    r, ep = size * .22, max(size * .05, .95)      # demi-epaisseur : encore lisible a 16 points
    melange = lambda a, b, t: tuple(a[i] + (b[i] - a[i]) * t for i in range(3))
    raw = bytearray()
    for y in range(size):
        raw.append(0)
        for x in range(size):
            px, py = x + .5, y + .5
            cx, cy = min(max(px, r), size - r), min(max(py, r), size - r)
            dedans = r - ((px - cx) ** 2 + (py - cy) ** 2) ** .5      # distance au bord
            if min(px, size - px, py, size - py) < r and (cx == px or cy == py):
                dedans = min(px, size - px, py, size - py)
            alpha = 1 if plein else max(0, min(1, dedans + .5))
            col = FOND if plein else melange(BORD, FOND, max(0, min(1, dedans - max(1, size / 96) + .5)))
            d = min(distance(px / size, py / size, a, b) for a, b in traits) * size
            col = melange(col, MENTHE, max(0, min(1, ep - d + .5)))
            raw += bytes([*(round(c) for c in col), round(255 * alpha)])

    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)) +
            chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))


def ico(traits, sizes=(16, 24, 32, 48, 64, 128, 256)):
    imgs = [png(s, traits) for s in sizes]
    head = struct.pack("<HHH", 0, 1, len(imgs))
    off = 6 + 16 * len(imgs)
    dirs = b""
    for s, data in zip(sizes, imgs):
        dirs += struct.pack("<BBBBHHII", s % 256, s % 256, 0, 0, 1, 32, len(data), off)
        off += len(data)
    return head + dirs + b"".join(imgs)


def icones():
    return {QWEN / "qwen-lanceur.ico": ico(SIGNE), UI / "icone.png": png(192, SIGNE, True), UI / "icone.ico": ico(BARRES)}


if __name__ == "__main__":
    for f, octets in icones().items():
        f.write_bytes(octets)
        print(f.name)
