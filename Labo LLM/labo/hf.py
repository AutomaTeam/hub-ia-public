"""Client de l'API publique Hugging Face : recherche filtree, fiche detaillee, fichiers GGUF groupes par quantification."""
import json
import re
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

from . import config, gguf, sysinfo

API = "https://huggingface.co/api"
UA = "LaboLLM/1.0 (+local)"
EXPAND = ["downloads", "likes", "tags", "pipeline_tag", "lastModified", "createdAt", "gguf", "library_name"]

_cache = {}


def _request(url, timeout=30):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/json"})
    tok = config.hf_token()
    if tok:
        req.add_header("Authorization", f"Bearer {tok}")
    with urllib.request.urlopen(req, timeout=timeout) as r:
        body = r.read().decode("utf-8", "replace")
        return body, r.headers


def get_json(url, ttl=300):
    hit = _cache.get(url)
    if hit and time.time() - hit[0] < ttl:
        return hit[1], hit[2]
    body, headers = _request(url)
    data = json.loads(body)
    nxt = None
    link = headers.get("Link") or ""
    m = re.search(r'<([^>]+)>;\s*rel="next"', link)
    if m:
        nxt = m.group(1)
    _cache[url] = (time.time(), data, nxt)
    if len(_cache) > 300:
        for k in sorted(_cache, key=lambda k: _cache[k][0])[:100]:
            _cache.pop(k, None)
    return data, nxt


PARAM_RE = re.compile(r"(?<![A-Za-z0-9.])(\d+(?:\.\d+)?)\s*[xX]?(\d+(?:\.\d+)?)?\s*([BbMm])(?![A-Za-z])")
ACTIVE_RE = re.compile(r"[-_]A(\d+(?:\.\d+)?)B(?![A-Za-z])", re.I)


def params_from_name(name):
    base = name.split("/")[-1]
    active = None
    a = ACTIVE_RE.search(base)
    if a:
        active = float(a.group(1))
        base = base[:a.start()] + base[a.end():]
    best = None
    for m in PARAM_RE.finditer(base):
        v = float(m.group(1)) * (float(m.group(2)) if m.group(2) else 1)
        v = v / 1000 if m.group(3) in "Mm" else v
        if best is None or v > best:
            best = v
    return best, active


def _slim(m):
    g = m.get("gguf") or {}
    tags = m.get("tags") or []
    lic = next((t.split(":", 1)[1] for t in tags if t.startswith("license:")), None)
    base_models = [t.split(":", 1)[1] for t in tags if t.startswith("base_model:") and t.count(":") == 1]
    pname, active = params_from_name(m["id"])
    params_b = round(g["total"] / 1e9, 2) if g.get("total") else pname
    if pname and (not params_b or params_b < pname * 0.5):
        params_b = pname          # total GGUF incoherent (fichier projecteur indexe en premier, etc.)
    langs = [t for t in tags if len(t) == 2 and t.isalpha() and t.islower()]
    return {
        "id": m["id"], "author": m["id"].split("/")[0], "name": m["id"].split("/")[-1],
        "downloads": m.get("downloads", 0), "likes": m.get("likes", 0),
        "pipeline": m.get("pipeline_tag"), "library": m.get("library_name"),
        "modified": m.get("lastModified"), "created": m.get("createdAt"),
        "arch": g.get("architecture"), "ctx": g.get("context_length"),
        "params_b": params_b, "active_b": active, "license": lic, "langs": langs,
        "base_model": base_models[0] if base_models else None,
        "gguf": bool(g) or "gguf" in tags,
        "moe": bool(active) or "moe" in " ".join(tags).lower(),
        "tags": [t for t in tags if ":" not in t][:25],
    }


def search(q="", author="", task="", sort="downloads", limit=60, gguf_only=True, tags=None, url=None):
    if url:
        if not url.startswith(API + "/models"):
            raise ValueError("adresse de page suivante refusee")
        data, nxt = get_json(url)
    else:
        params = [("limit", str(min(int(limit), 200))), ("sort", sort), ("direction", "-1")]
        if q:
            params.append(("search", q))
        if author:
            params.append(("author", author))
        if task:
            params.append(("pipeline_tag", task))
        if gguf_only:
            params.append(("filter", "gguf"))
        for t in tags or []:
            params.append(("filter", t))
        for e in EXPAND:
            params.append(("expand[]", e))
        data, nxt = get_json(f"{API}/models?{urllib.parse.urlencode(params)}")
    items = [_slim(m) for m in data]
    return {"items": items, "next": nxt}


NON_LLM = {"automatic-speech-recognition", "text-to-speech", "text-to-audio", "feature-extraction", "sentence-similarity",
           "text-to-image", "image-to-image", "audio-to-audio", "text-classification", "token-classification",
           "fill-mask", "zero-shot-classification", "image-classification", "object-detection", "text-ranking",
           "image-to-video", "text-to-video", "depth-estimation", "image-segmentation", "audio-classification"}


def is_llm(it):
    return it.get("pipeline") not in NON_LLM


def _group_files(siblings):
    """Regroupe les .gguf en variantes installables (parties multiples, sous-dossiers par quantification)."""
    groups = {}
    mmproj = []
    for s in siblings:
        path = s.get("path") or s.get("rfilename")
        if not path or not path.lower().endswith(".gguf"):
            continue
        size = s.get("size") or (s.get("lfs") or {}).get("size") or 0
        sha = (s.get("lfs") or {}).get("oid") or (s.get("lfs") or {}).get("sha256")
        entry = {"path": path, "size": size, "sha": sha}
        fname = path.split("/")[-1]
        if gguf.AUX_RE.search(fname):
            continue  # tête de prédiction auxiliaire, pas un modèle autonome
        if "mmproj" in fname.lower():
            mmproj.append(entry)
            continue
        key = gguf.SPLIT_RE.sub(".gguf", path)
        g = groups.setdefault(key, {"key": key, "files": [], "size": 0})
        g["files"].append(entry)
        g["size"] += size
    out = []
    for g in groups.values():
        g["files"].sort(key=lambda f: f["path"])
        label = g["key"].split("/")[-1]
        g["quant"] = gguf.quant_from_name(label) or gguf.quant_from_name(g["files"][0]["path"]) or label
        g["label"] = label.replace(".gguf", "")
        g["parts"] = len(g["files"])
        out.append(g)
    out.sort(key=lambda g: g["size"])
    mmproj.sort(key=lambda f: f["size"])
    return out, mmproj


def _bits(quant):
    q = (quant or "").upper().replace("UD-", "")
    table = {"F32": 32, "F16": 16, "BF16": 16, "FP16": 16, "Q8_0": 8.5, "Q6_K": 6.6, "Q5_K_M": 5.7, "Q5_K_S": 5.5,
             "Q5_0": 5.5, "Q4_K_M": 4.8, "Q4_K_S": 4.6, "Q4_0": 4.5, "IQ4_XS": 4.3, "IQ4_NL": 4.5, "MXFP4_MOE": 4.3,
             "Q3_K_L": 4.3, "Q3_K_M": 3.9, "Q3_K_S": 3.5, "IQ3_M": 3.7, "IQ3_XXS": 3.1, "Q2_K": 3.0, "IQ2_M": 2.7,
             "IQ2_XXS": 2.1, "IQ1_M": 1.8, "IQ1_S": 1.6}
    for k, v in table.items():
        if q.startswith(k):
            return v
    return None


def model(repo):
    if not re.fullmatch(r"[\w.\-]+/[\w.\-]+", repo):
        raise ValueError("nom de depot invalide")
    info, _ = get_json(f"{API}/models/{repo}?" + "&".join(f"expand[]={e}" for e in EXPAND + ["cardData", "gated"]))
    tree, nxt = get_json(f"{API}/models/{repo}/tree/main?recursive=true&limit=1000")
    pages = 0
    while nxt and pages < 10:
        more, nxt = get_json(nxt)
        tree += more
        pages += 1
    slim = _slim(info)
    card = info.get("cardData") or {}
    slim["gated"] = info.get("gated")
    slim["card_license"] = card.get("license")
    if not slim["base_model"] and card.get("base_model"):
        bm = card["base_model"]
        slim["base_model"] = bm[0] if isinstance(bm, list) else bm
    groups, mmproj = _group_files([t for t in tree if t.get("type") == "file"])
    mach = sysinfo.machine()
    for g in groups:
        g["fit"] = sysinfo.fit(g["size"], slim["params_b"], slim["active_b"], mach)
        g["bits"] = _bits(g["quant"])
    slim["variants"] = groups
    slim["mmproj"] = mmproj
    slim["machine"] = mach
    # quantification conseillee : la plus fidele qui tient sur le GPU, sinon la plus fidele en mixte
    best = None
    for level in ("gpu", "mixte"):
        cands = [g for g in groups if g["fit"]["level"] == level and (g["bits"] or 0) >= 3.5]
        if cands:
            best = max(cands, key=lambda g: (min(g["bits"] or 0, 8.5), -g["size"]))["key"]
            break
    slim["recommended"] = best
    readme = ""
    try:
        body, _h = _request(f"https://huggingface.co/{repo}/raw/main/README.md", timeout=20)
        readme = re.sub(r"^---.*?---\s*", "", body, flags=re.S)[:12000]
    except Exception:
        pass
    slim["readme"] = readme
    loc = [m for m in gguf.scan() if (m.get("repo") or "").lower() == repo.lower()]
    slim["installed"] = bool(loc)
    names = {Path(p).name.lower(): m["key"] for m in loc for p in m.get("parts", [m["path"]])}
    for g in groups:
        g["local_key"] = next((names[Path(f["path"]).name.lower()] for f in g["files"]
                               if Path(f["path"]).name.lower() in names), None)
    return slim


def enrich_fit(items, quant_bits=4.8):
    """Pour la liste de recherche : estimation a partir du nombre de parametres (quantification ~Q4_K_M)."""
    mach = sysinfo.machine()
    for it in items:
        if it.get("params_b"):
            size = it["params_b"] * 1e9 * quant_bits / 8
            it["fit"] = sysinfo.fit(size, it["params_b"], it.get("active_b"), mach)
            it["est_q4_gb"] = round(size / 2**30, 1)
        else:
            it["fit"] = None
    return items
