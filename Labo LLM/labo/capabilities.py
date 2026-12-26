"""Fonctions du modèle local, communes au Hub Windows et au Labo."""
import json
import re
import struct
import threading
from functools import lru_cache
from pathlib import Path

from . import config, gguf

PREFS = config.GODOT_AI_DIR / "capacites.json"
_LOCK = threading.RLock()


def read():
    try:
        data = json.loads(PREFS.read_text(encoding="utf-8-sig"))
    except FileNotFoundError:
        return {}
    if not isinstance(data, dict):
        raise ValueError("Format des préférences de modèles invalide")
    return data


def identifier(path):
    p = Path(path)
    if p.is_relative_to(config.JUNCTION_DIR):
        p = config.GODOT_AI_DIR / p.relative_to(config.JUNCTION_DIR)
    # Le lanceur Windows utilise l'alias des installations du Hub.
    return (p.parent.name if p.parent.parent == config.MODELS_DIR else str(p)).lower()


def enabled(path, feature):
    entry = read().get(identifier(path)) or {}
    return entry.get(feature, True) is True


@lru_cache(maxsize=32)
def _projector(path, size, modified):
    return gguf.read_header(path)[0]


def projector(model):
    """Le partage entre variantes exige la même famille, taille et largeur de projection."""
    if not model.get("complete") or model.get("error"):
        return None
    own = Path(model["folder"])
    shared = config.MODELS_DIR / "qwen4-35b-a3b-ud-q4_k_m" / "mmproj-F16.gguf"
    choices = sorted(own.glob("*mmproj*.gguf"))
    q4 = (model.get("arch") == "qwen4exp" and model.get("embd") == 2048
          and model.get("template_vision") and model.get("experts") == 256
          and re.search(r"qwen4[-_ ]35b[-_ ]a3b\b", model.get("gguf_name") or "", re.I))
    if q4 and shared not in choices:
        choices.append(shared)
    for p in choices:
        try:
            if not p.is_file() or p.resolve().parent != p.parent.resolve():
                continue
            stat = p.stat()
            meta = _projector(p, stat.st_size, stat.st_mtime_ns)
        except (OSError, ValueError, OverflowError, EOFError, struct.error):
            continue
        if not meta.get("clip.has_vision_encoder") or meta.get("general.architecture") != "clip":
            continue
        if meta.get("clip.vision.projection_dim") and meta["clip.vision.projection_dim"] != model.get("embd"):
            continue
        if p.parent != own and (meta.get("general.name") != "Qwen4-35B-A3B"
                                or meta.get("clip.vision.projection_dim") != 2048):
            continue
        return p
    return None


def describe(model, prefs):
    prefs = prefs.get(identifier(model["path"])) or {}
    proj = projector(model)
    tools = bool(model.get("complete") and not model.get("error") and model.get("template_tools"))
    if proj:
        note = "Projecteur installé" if proj.parent == Path(model["folder"]) else "Projecteur partagé entre variantes de Qwen4 35B"
    elif model.get("template_vision"):
        note = "Projecteur compatible introuvable"
    else:
        note = "Images non prises en charge par ce modèle"
    caps = {"vision_available": bool(proj), "tools_available": tools,
            "vision": bool(proj) and prefs.get("vision", True) is True,
            "tools": tools and prefs.get("tools", True) is True,
            "vision_note": note,
            "tools_note": "Appels d’outils dans les conversations Qwen" if tools else "Appels d’outils non détectés dans ce modèle"}
    model["mmproj"] = str(proj) if proj else None
    model["capabilities"] = caps
    return caps


def configure(key=None, changes=None):
    """Écrit uniquement des chemins issus de l'inventaire local, jamais du client."""
    with _LOCK:
        prefs = read()
        data = prefs.copy()
        models = [gguf.find(key)] if key else gguf.scan()
        result = {}
        for m in models:
            if m is None:
                raise ValueError("Modèle local introuvable")
            caps = describe(m, prefs)
            for name, value in (changes or {}).items():
                if name not in ("vision", "tools") or not isinstance(value, bool):
                    raise ValueError("Option de modèle invalide")
                if value and not caps[name + "_available"]:
                    raise ValueError(caps[name + "_note"])
                caps[name] = value
            data[identifier(m["path"])] = {"vision": caps["vision"], "tools": caps["tools"],
                                            "projector": m["mmproj"]}
            result[m["key"]] = caps
        if data != prefs:
            PREFS.parent.mkdir(exist_ok=True, parents=True)
            config.ecrire_atomique(PREFS, json.dumps(data, ensure_ascii=False, indent=2))
        return result if not key else result[models[0]["key"]]
