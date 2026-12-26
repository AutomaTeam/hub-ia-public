"""Pièces jointes du fil actif, sans lecture de chemins fournis par le modèle."""
import base64
from collections import OrderedDict
import uuid


def decode(source):
    if not isinstance(source, dict):
        return None
    data = source.get("data")
    if not isinstance(data, str) or not data or len(data) > 8 * 1024**2:
        return None
    try:
        raw = base64.b64decode(data, validate=True)
    except ValueError:
        return None
    if raw.startswith(b"\x89PNG\r\n\x1a\n"):
        return "image/png", raw
    if raw.startswith(b"\xff\xd8\xff"):
        return "image/jpeg", raw
    if raw.startswith((b"GIF87a", b"GIF89a")):
        return "image/gif", raw
    if raw.startswith(b"RIFF") and raw[8:12] == b"WEBP":
        return "image/webp", raw
    return None


class Visuels:
    def __init__(self):
        self.cache = OrderedDict()
        self.size = 0

    def add(self, blocks):
        ids = []
        if not isinstance(blocks, list):
            return ids
        for x in blocks:
            if not isinstance(x, dict) or x.get("type") != "image":
                continue
            image = decode(x.get("source", x))
            if image is None:
                continue
            key = uuid.uuid4().hex
            self.cache[key] = image
            self.size += len(image[1])
            ids.append(key)
            while self.size > 48 * 1024**2 or len(self.cache) > 96:
                self.size -= len(self.cache.popitem(last=False)[1][1])
            if len(ids) == 6:
                break
        return ids
