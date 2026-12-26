"""Gestionnaire de telechargements Hugging Face : reprise (Range), pause, annulation, verification SHA-256,
installation au format du hub (dossier HuggingFace\\<alias>\\installed.json)."""
import hashlib
import json
import re
import shutil
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

from . import config, hf, capabilities

CHUNK = 4 * 1024 * 1024
STATE_FILE = config.DATA_DIR / "telechargements.json"


class _StripAuthOnRedirect(urllib.request.HTTPRedirectHandler):
    """Le jeton Hugging Face ne doit pas partir vers le CDN (URL signees) apres redirection."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        new = super().redirect_request(req, fp, code, msg, headers, newurl)
        if new is not None and urllib.parse.urlparse(newurl).hostname != urllib.parse.urlparse(req.full_url).hostname:
            new.headers.pop("Authorization", None)
            new.unredirected_hdrs.pop("Authorization", None)
        return new


_opener = urllib.request.build_opener(_StripAuthOnRedirect())


def slug(s):
    return re.sub(r"[^a-z0-9._-]+", "-", s.lower()).strip("-")


class Download:
    def __init__(self, d):
        self.__dict__.update(d)

    def public(self):
        d = {k: v for k, v in self.__dict__.items() if not k.startswith("_")}
        return d


class Manager:
    def __init__(self, log):
        self.log = log
        self.items = []
        self._lock = threading.Lock()
        self._ecriture = threading.Lock()
        self._wake = threading.Event()
        self._current = None
        self._load()
        threading.Thread(target=self._worker, daemon=True, name="downloads").start()

    # -- persistance ---------------------------------------------------------------
    def _load(self):
        try:
            for d in json.loads(STATE_FILE.read_text(encoding="utf-8")):
                if d.get("status") in ("en cours", "vérification"):
                    d["status"] = "en pause"
                if d.get("alias"):
                    d["dest"] = str(config.MODELS_DIR / d["alias"])
                self.items.append(Download(d))
        except Exception:
            pass

    def _save(self):
        with self._ecriture:        # la file et les boutons enregistrent en meme temps, sur le meme fichier temporaire
            with self._lock:
                data = [i.public() for i in self.items]
            tmp = STATE_FILE.with_suffix(".tmp")
            tmp.write_text(json.dumps(data, ensure_ascii=False, indent=1), encoding="utf-8")
            tmp.replace(STATE_FILE)

    # -- API -----------------------------------------------------------------------
    def list(self):
        with self._lock:
            return [i.public() for i in self.items]

    def add(self, repo, variant_key, mmproj_path=None, alias=None):
        info = hf.model(repo)
        var = next((v for v in info["variants"] if v["key"] == variant_key), None)
        if not var:
            raise ValueError("variante introuvable dans le depot")
        files = list(var["files"])
        if mmproj_path:
            mp = next((m for m in info["mmproj"] if m["path"] == mmproj_path), None)
            if mp:
                files.append(mp)
        total = sum(f["size"] for f in files)
        alias = slug(alias or f"{info['name'].replace('-GGUF', '').replace('-gguf', '')}-{var['quant']}")
        dest = config.MODELS_DIR / alias
        free = shutil.disk_usage(config.MODELS_DIR if config.MODELS_DIR.exists() else config.DATA_DIR).free
        already = sum((dest / Path(f["path"]).name).stat().st_size for f in files if (dest / Path(f["path"]).name).exists())
        part = sum((dest / (Path(f["path"]).name + ".part")).stat().st_size for f in files
                   if (dest / (Path(f["path"]).name + ".part")).exists())
        if total - already - part > free - 2 * 2**30:
            raise ValueError(f"place insuffisante : {total / 2**30:.1f} Go nécessaires, {free / 2**30:.1f} Go libres")
        with self._lock:
            if any(i.alias == alias and i.status in ("en attente", "en cours", "vérification", "en pause") for i in self.items):
                raise ValueError("ce modèle est déjà dans la file de téléchargement")
            nid = max([i.id for i in self.items] + [0]) + 1
            d = Download({"id": nid, "repo": repo, "variant": variant_key, "quant": var["quant"], "alias": alias,
                          "name": f"{info['name'].replace('-GGUF', '')} {var['quant']} ({info['author']})",
                          "files": [{"path": f["path"], "size": f["size"], "sha": f.get("sha"), "done": 0} for f in files],
                          "total": total, "done": 0, "speed": 0, "status": "en attente", "error": None,
                          "created": time.time(), "finished": None, "dest": str(dest), "params_b": info.get("params_b")})
            self.items.append(d)
        self._save()
        self._wake.set()
        self.log(f"Téléchargement ajouté : {d.name} ({total / 2**30:.1f} Go)")
        return d.public()

    def _get(self, did):
        with self._lock:
            return next((i for i in self.items if i.id == did), None)

    def pause(self, did):
        d = self._get(did)
        if d and d.status in ("en cours", "en attente"):
            d.status = "en pause"
            self._save()

    def resume(self, did):
        d = self._get(did)
        if d and d.status in ("en pause", "erreur"):
            d.status, d.error = "en attente", None
            self._save()
            self._wake.set()

    def cancel(self, did):
        d = self._get(did)
        if not d:
            return
        prev = d.status
        d.status = "annulé"
        if prev in ("en cours", "vérification"):
            time.sleep(1.5)
        dest = Path(d.dest)
        for f in d.files:
            p = dest / (Path(f["path"]).name + ".part")
            if p.exists():
                try:
                    p.unlink()
                except Exception:
                    pass
        try:
            if dest.exists() and not any(dest.iterdir()):
                dest.rmdir()
        except Exception:
            pass
        self._save()

    def remove(self, did):
        with self._lock:
            self.items = [i for i in self.items if not (i.id == did and i.status in ("terminé", "annulé", "erreur"))]
        self._save()

    def active(self):
        with self._lock:
            return any(i.status in ("en cours", "vérification", "en attente") for i in self.items)

    # -- travail -------------------------------------------------------------------
    def _worker(self):
        while True:
            self._wake.wait(5)
            self._wake.clear()
            while True:
                with self._lock:
                    d = next((i for i in self.items if i.status == "en attente"), None)
                if not d:
                    break
                d.status = "en cours"
                self._save()
                try:
                    self._run(d)
                    if d.status == "en cours":
                        self._install(d)
                        d.status, d.finished, d.speed = "terminé", time.time(), 0
                        self.log(f"Modèle installé : {d.name} → {d.dest}")
                except Exception as e:
                    if d.status == "en cours":
                        d.status, d.error = "erreur", str(e)
                        self.log(f"Téléchargement en erreur ({d.name}) : {e}")
                self._save()

    def _run(self, d):
        dest = Path(d.dest)
        dest.mkdir(parents=True, exist_ok=True)
        verify = config.load_settings().get("verify_sha", True)
        for f in d.files:
            name = Path(f["path"]).name
            final = dest / name
            if final.exists() and final.stat().st_size == f["size"]:
                f["done"] = f["size"]
                continue
            self._fetch(d, f, final, verify)
            if d.status != "en cours":
                return

    def _fetch(self, d, f, final, verify):
        part = final.with_name(final.name + ".part")
        url = f"https://huggingface.co/{d.repo}/resolve/main/{urllib.parse.quote(f['path'])}"
        attempts = 0
        while True:
            have = part.stat().st_size if part.exists() else 0
            if have >= f["size"] > 0:
                break
            req = urllib.request.Request(url, headers={"User-Agent": hf.UA})
            tok = config.hf_token()
            if tok:
                req.add_header("Authorization", f"Bearer {tok}")
            if have:
                req.add_header("Range", f"bytes={have}-")
            try:
                with _opener.open(req, timeout=60) as r:
                    if have and r.status != 206:
                        have = 0
                        part.unlink(missing_ok=True)
                    mode = "ab" if have else "wb"
                    t0, n0 = time.time(), have
                    with open(part, mode) as out:
                        while True:
                            if d.status != "en cours":
                                return
                            buf = r.read(CHUNK)
                            if not buf:
                                break
                            out.write(buf)
                            have += len(buf)
                            f["done"] = have
                            d.done = sum(x["done"] for x in d.files)
                            dt = time.time() - t0
                            if dt > 1.5:
                                d.speed = (have - n0) / dt
                                t0, n0 = time.time(), have
                attempts = 0
            except urllib.error.HTTPError as e:
                if e.code in (401, 403):
                    raise RuntimeError("accès refusé : modèle protégé, ajoutez un jeton Hugging Face dans Réglages "
                                       "et acceptez les conditions sur la page du modèle")
                if e.code == 416:
                    break
                attempts += 1
                if attempts > 6:
                    raise
                time.sleep(min(30, 2 ** attempts))
            except Exception:
                attempts += 1
                if attempts > 8:
                    raise
                time.sleep(min(30, 2 ** attempts))
        if d.status != "en cours":
            return
        if f["size"] and part.stat().st_size != f["size"]:
            raise RuntimeError(f"taille inattendue pour {final.name}")
        if verify and f.get("sha") and len(f["sha"]) == 64:
            d.status = "vérification"
            h = hashlib.sha256()
            with open(part, "rb") as fh:
                while d.status == "vérification":
                    b = fh.read(16 * 1024 * 1024)
                    if not b:
                        break
                    h.update(b)
            if d.status != "vérification":
                return
            d.status = "en cours"
            if h.hexdigest() != f["sha"]:
                part.unlink(missing_ok=True)
                raise RuntimeError(f"empreinte SHA-256 incorrecte pour {final.name} (fichier supprimé, relancez)")
        part.replace(final)

    def _install(self, d):
        dest = Path(d.dest)
        models = [f for f in d.files if "mmproj" not in f["path"].lower()]
        proj = [f for f in d.files if "mmproj" in f["path"].lower()]
        meta = {
            "Path": config.hub_path(dest / Path(models[0]["path"]).name),
            "Projector": config.hub_path(dest / Path(proj[0]["path"]).name) if proj else None,
            "Name": d.name,
            "Bytes": d.total,
            "Alias": d.alias,
            "Parts": [{"Sha": f.get("sha"), "Bytes": f["size"], "Path": Path(f["path"]).name} for f in d.files],
            "Context": 0,
            "Repo": d.repo,
            "Quant": d.quant,
            "Source": "Labo LLM",
        }
        (dest / "installed.json").write_text(json.dumps(meta, indent=4, ensure_ascii=False), encoding="utf-8")
        try:
            capabilities.configure()
        except (OSError, ValueError) as exc:
            self.log(f"Fonctions du modèle à vérifier dans Mes modèles : {exc}")
