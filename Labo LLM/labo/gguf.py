"""Lecture des en-tetes GGUF (sans charger le modele) et inventaire des modeles installes."""
import json
import os
import re
import struct
import threading
from pathlib import Path

from . import config

FTYPES = {0: "F32", 1: "F16", 2: "Q4_0", 3: "Q4_1", 7: "Q8_0", 8: "Q5_0", 9: "Q5_1", 10: "Q2_K", 11: "Q3_K_S",
          12: "Q3_K_M", 13: "Q3_K_L", 14: "Q4_K_S", 15: "Q4_K_M", 16: "Q5_K_S", 17: "Q5_K_M", 18: "Q6_K",
          19: "IQ2_XXS", 20: "IQ2_XS", 21: "Q2_K_S", 22: "IQ3_XS", 23: "IQ3_XXS", 24: "IQ1_S", 25: "IQ4_NL",
          26: "IQ3_S", 27: "IQ3_M", 28: "IQ2_S", 29: "IQ2_M", 30: "IQ4_XS", 31: "IQ1_M", 32: "BF16",
          36: "TQ1_0", 37: "TQ2_0", 38: "MXFP4_MOE"}

QUANT_RE = re.compile(r"(?<![A-Za-z0-9])(UD-)?(IQ\d_[A-Z]+|Q\d_K_[SMLX]{1,2}|Q\d_K|Q\d_\d|Q\d_K_XL|TQ\d_\d|MXFP4(?:_MOE)?|"
                      r"BF16|F16|F32|FP16|FP8)(?![A-Za-z0-9])", re.I)
# Poids de prédiction spéculative séparés du modèle principal.
AUX_RE = re.compile(r"^mtp[-_.]|(?:^|[-_.])dflash(?:[-_.]?2)?[-_.]", re.I)
SPLIT_RE = re.compile(r"-(\d{5})-of-(\d{5})\.gguf$", re.I)

_SCALARS = {0: "<B", 1: "<b", 2: "<H", 3: "<h", 4: "<I", 5: "<i", 6: "<f", 7: "<?", 10: "<Q", 11: "<q", 12: "<d"}
_WANTED_SUFFIX = ("context_length", "block_count", "expert_count", "expert_used_count", "embedding_length",
                  "attention.head_count", "attention.head_count_kv")


def quant_from_name(name):
    m = QUANT_RE.search(name)
    if not m:
        return None
    return ((m.group(1) or "") + m.group(2)).upper()


def read_header(path):
    """Metadonnees utiles + nombre exact de parametres (somme des tenseurs de ce fichier)."""
    meta = {}
    params = 0
    with open(path, "rb") as f:
        rd = f.read

        def u32():
            return struct.unpack("<I", rd(4))[0]

        def u64():
            return struct.unpack("<Q", rd(8))[0]

        def string():
            n = u64()
            return rd(n).decode("utf-8", "replace")

        def skip_value(t):
            if t in _SCALARS:
                f.seek(struct.calcsize(_SCALARS[t]), 1)
            elif t == 8:
                f.seek(u64(), 1)
            elif t == 9:
                it, n = u32(), u64()
                if it in _SCALARS:
                    f.seek(struct.calcsize(_SCALARS[it]) * n, 1)
                elif it == 8:
                    for _ in range(n):
                        f.seek(u64(), 1)
                else:
                    for _ in range(n):
                        skip_value(it)
            else:
                raise ValueError(f"type GGUF inconnu {t}")

        def value(t):
            if t in _SCALARS:
                fmt = _SCALARS[t]
                return struct.unpack(fmt, rd(struct.calcsize(fmt)))[0]
            if t == 8:
                return string()
            skip_value(t)
            return None

        if rd(4) != b"GGUF":
            raise ValueError("pas un fichier GGUF")
        version = u32()
        n_tensors, n_kv = u64(), u64()
        meta["gguf_version"] = version
        for _ in range(n_kv):
            key = string()
            t = u32()
            if key in ("general.architecture", "general.name", "general.file_type", "general.size_label",
                       "general.basename", "general.finetune", "split.count", "general.license",
                       "general.quantized_by", "clip.has_vision_encoder", "clip.vision.projection_dim") or key.endswith(_WANTED_SUFFIX):
                meta[key] = value(t)
            elif key == "tokenizer.chat_template":
                meta["has_chat_template"] = True
                template = str(value(t) or "").lower()
                meta["template_tools"] = "tools" in template and ("tool_call" in template or "function_call" in template)
                meta["template_vision"] = "image" in template or "vision" in template
            else:
                skip_value(t)
        for _ in range(n_tensors):
            string()
            nd = u32()
            dims = struct.unpack(f"<{nd}Q", rd(8 * nd))
            u32()
            u64()
            p = 1
            for d in dims:
                p *= d
            params += p
    return meta, params


_cache_lock = threading.Lock()
_CACHE_FILE = config.DATA_DIR / "cache-gguf.json"


def _load_cache():
    try:
        return json.loads(_CACHE_FILE.read_text(encoding="utf-8"))
    except Exception:
        return {}


def describe(first_part):
    """Description complete d'un modele (toutes ses parties), mise en cache selon taille + date."""
    first_part = Path(first_part)
    parts = [first_part]
    m = SPLIT_RE.search(first_part.name)
    if m:
        total = int(m.group(2))
        stem = first_part.name[:m.start()]
        parts = [first_part.with_name(f"{stem}-{i:05d}-of-{total:05d}.gguf") for i in range(1, total + 1)]
    stats = [(p, p.stat()) for p in parts if p.exists()]
    sig = "caps1|" + "|".join(f"{p.name}:{s.st_size}:{int(s.st_mtime)}" for p, s in stats)
    key = str(first_part).lower()
    with _cache_lock:
        cache = _load_cache()
        if key in cache and cache[key].get("sig") == sig:
            return cache[key]["info"]
    info = {"path": str(first_part), "parts": [str(p) for p, _ in stats], "bytes": sum(s.st_size for _, s in stats),
            "complete": len(stats) == len(parts)}
    params = 0
    meta = {}
    try:
        for i, (p, _) in enumerate(stats):
            mm, pp = read_header(p)
            params += pp
            if i == 0:
                meta = mm
    except Exception as e:
        info["error"] = str(e)
    arch = meta.get("general.architecture", "")
    info.update({
        "arch": arch,
        "gguf_name": meta.get("general.name"),
        "size_label": meta.get("general.size_label"),
        "quant": FTYPES.get(meta.get("general.file_type")) or quant_from_name(first_part.name),
        "quant_name": quant_from_name(first_part.name),
        "ctx_train": meta.get(f"{arch}.context_length"),
        "layers": meta.get(f"{arch}.block_count"),
        "experts": meta.get(f"{arch}.expert_count"),
        "experts_used": meta.get(f"{arch}.expert_used_count"),
        "embd": meta.get(f"{arch}.embedding_length"),
        "heads_kv": meta.get(f"{arch}.attention.head_count_kv"),
        "chat_template": bool(meta.get("has_chat_template")),
        "template_tools": bool(meta.get("template_tools")),
        "template_vision": bool(meta.get("template_vision")),
        "params": params,
        "params_b": round(params / 1e9, 2) if params else None,
    })
    m_act = re.search(r"[-_]A(\d+(?:\.\d+)?)B(?![A-Za-z])", f"{first_part.parent.name} {first_part.name}", re.I)
    if m_act:
        info["active_b"] = float(m_act.group(1))
    elif info["experts"] and info["experts_used"] and params:
        # MoE : estimation des parametres actifs (partie commune ~ 5 %, experts au prorata)
        info["active_b"] = round(params / 1e9 * (0.05 + 0.95 * info["experts_used"] / info["experts"]), 2)
    with _cache_lock:
        cache = _load_cache()
        cache[key] = {"sig": sig, "info": info}
        try:
            _CACHE_FILE.write_text(json.dumps(cache), encoding="utf-8")
        except Exception:
            pass
    return info


def _installed_meta(folder):
    f = folder / "installed.json"
    if f.exists():
        try:
            return json.loads(f.read_text(encoding="utf-8-sig"))
        except Exception:
            return {}
    return {}


def hub_models():
    """Noms des dossiers de modeles utilises par le hub ou l'Atelier (a proteger contre la suppression)."""
    used = set()
    try:
        txt = (config.GODOT_AI_DIR / "claude-llama-8080.etat.txt").read_text(encoding="utf-8", errors="ignore")
        for m in re.finditer(r'"([^"]+\.gguf)"', txt):
            used.add(Path(m.group(1)).parent.name.lower())
    except Exception:
        pass
    try:
        hub = config.HUB_SCRIPT.read_text(encoding="utf-8", errors="ignore")
        for m in re.finditer(r"HuggingFace[\\/]([A-Za-z0-9_.-]+)", hub):
            used.add(m.group(1).lower())
    except Exception:
        pass
    try:
        st = json.loads((config.GODOT_AI_DIR / "atelier-startup.json").read_text(encoding="utf-8-sig"))
        if st.get("Alias"):
            used.add(st["Alias"].lower())
    except Exception:
        pass
    return used


def scan():
    """Tous les .gguf installes (hors projecteurs mmproj), une entree par modele (parties regroupees)."""
    out = []
    used = hub_models()
    for root in config.model_dirs():
        if not root.exists():
            continue
        for dirpath, _dirs, files in os.walk(root):
            folder = Path(dirpath)
            ggufs = sorted(f for f in files if f.lower().endswith(".gguf"))
            mmproj = [f for f in ggufs if "mmproj" in f.lower()]
            meta = _installed_meta(folder)
            for f in ggufs:
                if f in mmproj or AUX_RE.search(f):
                    continue
                m = SPLIT_RE.search(f)
                if m and int(m.group(1)) != 1:
                    continue
                p = folder / f
                try:
                    info = describe(p)
                except Exception as e:
                    info = {"path": str(p), "error": str(e), "bytes": p.stat().st_size}
                info["key"] = str(p)
                info["folder"] = str(folder)
                info["mmproj"] = str(folder / mmproj[0]) if mmproj else None
                info["alias"] = meta.get("Alias") or folder.name
                info["name"] = meta.get("Name") or info.get("gguf_name") or f[:-5]
                info["repo"] = meta.get("Repo")
                if not info["repo"]:
                    # installe par le hub ou a la main : on devine le depot d'origine (« Nom (auteur) » + alias)
                    am = re.search(r"\(([\w.-]+)\)\s*$", info["name"] or "")
                    if am:
                        info["repo_guess"] = am.group(1).lower()
                info["used_by_hub"] = folder.parent == config.MODELS_DIR and folder.name.lower() in used
                info["kind"] = "local"
                out.append(info)
    out.sort(key=lambda i: i.get("name", "").lower())
    return out


def find(key):
    for m in scan():
        if m["key"].lower() == str(key).lower():
            return m
    return None
