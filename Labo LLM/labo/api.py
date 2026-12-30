"""Serveur HTTP local : interface web (dossier ui) et API JSON utilisee par l'interface (et plus tard par le hub)."""
import csv
import gzip
import hashlib
import io
import json
import mimetypes
import os
import re
import subprocess
import threading
import time
import traceback
import urllib.parse
from collections import deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from . import VERSION, capabilities, config, conversations, db, distant, downloads, engine as eng, gguf, hf, pieces, runner as R, serveur, suites as S, sysinfo, qr

NO_WINDOW = 0x08000000


class Log:
    def __init__(self):
        self.lines = deque(maxlen=800)
        self.n = 0
        self._lock = threading.Lock()
        self.file = config.LOG_DIR / "labo.log"

    def __call__(self, msg):
        with self._lock:
            self.n += 1
            self.lines.append({"id": self.n, "t": time.time(), "msg": msg})
        try:
            with open(self.file, "a", encoding="utf-8") as f:
                f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + msg + "\n")
        except Exception:
            pass

    def since(self, i):
        with self._lock:
            return [l for l in self.lines if l["id"] > i]


class App:
    def __init__(self):
        self.log = Log()
        db.mark_interrupted()
        self.monitor = sysinfo.Monitor()
        self.engine = eng.Engine(self.log)
        self.downloads = downloads.Manager(self.log)
        self.runner = R.Runner(self.engine, self.monitor, self.log)
        self.tuner = serveur.Tuner(self.engine, self.log)
        self.runner.paused = self.tuner.active
        self.last_ping = time.time()      # derniere interrogation par la fenetre du Labo
        self.hub_seen = 0.0               # le hub affiche l'onglet Labo LLM (garde le Labo en marche)
        self.goto = None                  # page demandee par le hub, transmise a la fenetre ouverte
        self.started = time.time()
        self._local_cache = (0, 0)
        self.static = {}
        self._sys_cache = (0, None)
        self.log(f"Labo LLM {VERSION} démarré")

    def system(self):
        t, v = self._sys_cache
        if v and time.time() - t < 30:
            v = dict(v)
            v["hub"] = sysinfo.hub_server()
            return v
        s = config.load_settings()
        tok = s.get("hf_token") or ""
        v = {"version": VERSION, "practical": True, "godot": True, "machine": sysinfo.machine(), "gpu": sysinfo.gpu(), "ram": sysinfo.ram(),
             "disk": sysinfo.disk(), "llama": sysinfo.llama_version(), "hub": sysinfo.hub_server(),
             "paths": {"models": str(config.MODELS_DIR), "data": str(config.DATA_DIR), "llama": str(config.LLAMA_DIR),
                       "suites": str(config.USER_SUITES_DIR)},
             "settings": {**s, "hf_token": ("•••• " + tok[-4:]) if tok else "", "has_token": bool(tok)}}
        self._sys_cache = (time.time(), v)
        return v

    def live(self, since_t, since_log, detached=True):
        self.last_ping = time.time()
        goto = None
        if detached:
            goto, self.goto = self.goto, None
        return {"t": time.time(), "goto": goto, "samples": self.monitor.since(since_t), "logs": self.log.since(since_log),
                "runner": self.runner.state(), "engine": self.engine.status(), "downloads": self.downloads.list(),
                "tuner": self.tuner.status()}

    def window_open(self):
        return time.time() - self.last_ping < 5

    def hub_status(self, keep=False):
        """Resume compact pour le Hub IA (onglet Labo LLM). N'est pas compte comme une fenetre ouverte."""
        now = time.time()
        if keep:
            self.hub_seen = now
        st = self.runner.state()
        cur = st["current"]
        if cur:
            cur = {k: cur.get(k) for k in ("run_id", "model", "phase", "suite", "test", "done", "total", "eta", "started")}
        runs = db.list_runs()
        recent = [{"id": r["id"], "model_name": r["model_name"], "status": r["status"], "created": r["created"],
                   "finished": r["finished"], "score": (r.get("summary") or {}).get("score"), "nuit": bool((r.get("options") or {}).get("nuit")),
                   "tg": (r.get("summary") or {}).get("tg") or (r.get("summary") or {}).get("bench_tg"),
                   "suites": len(r.get("suites") or [])} for r in runs[:6]]
        top = [{"run_id": x["run_id"], "model_name": x["model_name"], "quant": x["quant"], "kind": x["kind"],
                "score": x["summary"].get("score"), "tg": x["summary"].get("tg") or x["summary"].get("bench_tg"),
                "suites": len([v for v in (x["summary"].get("by_suite") or {}).values() if v.get("score") is not None])}
               for x in self.leaderboard(runs=runs)[:6]]
        t, n = self._local_cache
        if now - t > 60:
            try:
                n = len(gguf.scan())
            except Exception:
                n = 0
            self._local_cache = (now, n)
        dls = [{"name": d.get("name"), "status": d.get("status"), "done": d.get("done"), "total": d.get("total"),
                "speed": d.get("speed")} for d in self.downloads.list() if d.get("status") in ("en cours", "en attente", "vérification", "en pause")]
        eng_st = self.engine.status()
        done = [{"id": d.get("id"), "name": d.get("name"), "status": d.get("status"), "finished": d.get("finished")}
                for d in self.downloads.list() if d.get("status") in ("terminé", "erreur") and (d.get("finished") or now) > now - 1800]
        return {"tuner": self.tuner.status(), "dl_done": done, "server": serveur.server_info(), "remote": distant.status(),
                "app": "labo-llm", "version": VERSION, "uptime": now - self.started, "window": self.window_open(),
                "ui_age": now - self.last_ping, "current": cur, "queue": len(st["queue"]),
                "engine": {"running": eng_st["running"], "model": eng_st["model"], "port": eng_st["port"]},
                "downloads": dls, "top": top, "recent": recent, "runs": len(runs), "local_models": n,
                "auto_quit_minutes": float(config.load_settings().get("auto_quit_minutes") or 0),
                "nuit": {"attente": self.runner.nuit_attente(), "bilan": _bilan_nuit()}}

    def leaderboard(self, mode="latest", runs=None):
        if runs is None:
            runs = db.list_runs()
        runs = [r for r in runs if r["status"] == "terminé" and (r.get("summary") or {}).get("by_suite")]
        best = {}
        for r in runs:
            k = r["model_key"]
            cur = best.get(k)
            if mode == "best":
                score = r["summary"].get("score")
                prev = cur["summary"].get("score") if cur else None
                if not cur or (score is not None and (prev is None or score > prev)):
                    best[k] = r
            else:
                # derniere execution, mais on fusionne les suites passees separement (score par suite le plus recent)
                if not cur:
                    best[k] = {**r, "summary": json.loads(json.dumps(r["summary"])), "runs": [r["id"]]}
                else:
                    cur["runs"].append(r["id"])
                    for sid, v in r["summary"]["by_suite"].items():
                        cur["summary"]["by_suite"].setdefault(sid, v)
                    for f in ("bench_pp", "bench_tg", "tg", "pp", "ttft", "vram_peak", "load_time"):
                        if cur["summary"].get(f) is None and r["summary"].get(f) is not None:
                            cur["summary"][f] = r["summary"][f]
        out = []
        for r in best.values():
            s = r["summary"]
            scores = [v["score"] for v in s["by_suite"].values() if v.get("score") is not None]
            s["score"] = round(sum(scores) / len(scores), 1) if scores else None
            out.append({"model_key": r["model_key"], "model_name": r["model_name"], "quant": r["quant"],
                        "size_bytes": r["size_bytes"], "params_b": r["params_b"], "kind": r["model_kind"],
                        "run_id": r["id"], "runs": r.get("runs", [r["id"]]), "finished": r["finished"], "summary": s,
                        "tag": r.get("tag")})
        out.sort(key=lambda x: (x["summary"]["score"] is None, -(x["summary"]["score"] or 0)))
        return out


APP = None


def _json_default(o):
    if isinstance(o, Path):
        return str(o)
    if isinstance(o, (set, tuple)):
        return list(o)
    return str(o)


# Reponses longues qui se repetent sur le telephone ; jamais celles de connexion ou de configuration.
COMPRESSIBLES = re.compile(r"/api/(suites|runs(/\d+)?|leaderboard|live|local|workspace|conv/(state|projects|modifs(/(fichier|page))?)|hf/(search|model))")
_paquets = {}           # fichier de l'interface -> (empreinte, contenu compresse)


class Handler(BaseHTTPRequestHandler):
    server_version = "LaboLLM"
    protocol_version = "HTTP/1.1"
    # Un iPhone qui s'endort ne ferme pas ses connexions : sans delai, leurs fils attendraient jusqu'a l'arret du Labo.
    # Plus long que les 300 s des navigateurs, pour que ce soit toujours eux qui ferment une connexion encore utilisee.
    timeout = 330
    # En-tetes et corps partent en deux envois : l'algorithme de Nagle retiendrait le second sur le reseau.
    disable_nagle_algorithm = True

    def log_message(self, fmt, *args):
        pass

    # -- utilitaires ---------------------------------------------------------------------------------------------
    def send_response(self, code, message=None):
        self._commencee = True
        super().send_response(code, message)

    def _gzip_accepte(self):
        for x in self.headers.get("Accept-Encoding", "").split(","):
            nom, _, q = x.partition(";")
            if nom.strip().lower() == "gzip":
                return not re.fullmatch(r"\s*q\s*=\s*0(\.0*)?\s*", q)
        return False

    def send_json(self, data, code=200):
        body = json.dumps(data, ensure_ascii=False, default=_json_default).encode("utf-8")
        packed = (self.command == "GET" and code == 200 and len(body) >= 12288
                  and bool(COMPRESSIBLES.fullmatch(self.path.split("?")[0])) and self._gzip_accepte())
        # Liste des suites : lourde et presque toujours la meme. Le navigateur la garde et demande seulement si elle a change.
        garde = self.command == "GET" and code == 200 and self.path == "/api/suites"
        etag = f'"{hashlib.sha256(body).hexdigest()[:32]}{"-gz" if packed else ""}"' if garde else None
        if garde and self.headers.get("If-None-Match") == etag:
            self.send_response(304)
            self.send_header("ETag", etag)
            self.send_header("Cache-Control", "private, no-cache")
            return self.end_headers()
        if packed:
            body = gzip.compress(body, compresslevel=1)
        self.send_response(code)
        if garde:
            self.send_header("ETag", etag)
        if packed:
            self.send_header("Content-Encoding", "gzip")
            self.send_header("Vary", "Accept-Encoding")
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "private, no-cache" if garde else "no-store")
        self.end_headers()
        self.wfile.write(body)

    def send_bytes(self, body, ctype, name=None, cache=None):
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        if cache:
            self.send_header("Cache-Control", cache)
        self.send_header("Content-Length", str(len(body)))
        if name:
            self.send_header("Content-Disposition", f'attachment; filename="{name}"')
        self.end_headers()
        self.wfile.write(body)

    def parse_request(self):
        # le corps est toujours lu d'emblee : une route qui ne s'en sert pas ne le laisse pas sur la connexion
        # (HTTP/1.1 garde la connexion ouverte : il serait lu comme le debut de la requete suivante)
        ok = super().parse_request()
        self._commencee = False
        self._raw = b""
        if ok and self.command == "POST" and self.path.split("?")[0] == "/api/conv/file":
            self.close_connection = True         # gros fichier : lu par sa route seulement, apres les controles d'acces
        elif ok and self.command in ("POST", "PUT", "DELETE", "PATCH"):
            n = int(self.headers.get("Content-Length") or 0)
            self._raw = self.rfile.read(n) if n > 0 else b""
        return ok

    def body(self):
        if not self._raw:
            return {}
        return json.loads(self._raw.decode("utf-8"))

    def _origin_ok(self):
        # seules les pages du Labo lui-meme peuvent appeler l'API en ecriture (pas un autre site ouvert dans le navigateur)
        o = self.headers.get("Origin")
        return o in (None, f"http://{config.APP_HOST}:{config.APP_PORT}", f"http://localhost:{config.APP_PORT}")

    def _host_ok(self):
        # un site peut faire pointer son propre nom vers 127.0.0.1 : sans ce controle, il lirait l'API (code du telephone compris)
        return (self.headers.get("Host") or "").lower() in (f"{config.APP_HOST}:{self.server.server_port}", f"localhost:{self.server.server_port}")

    # -- routes ----------------------------------------------------------------------------------------------------
    def do_GET(self):
        if not self._host_ok():
            return self.send_json({"error": "hôte refusé"}, 403)
        self._dispatch("GET")

    def do_POST(self):
        if not (self._host_ok() and self._origin_ok()):
            return self.send_json({"error": "origine refusée"}, 403)
        self._dispatch("POST")

    def do_DELETE(self):
        if not (self._host_ok() and self._origin_ok()):
            return self.send_json({"error": "origine refusée"}, 403)
        self._dispatch("DELETE")

    def _dispatch(self, method):
        u = urllib.parse.urlparse(self.path)
        qs = {k: v[-1] for k, v in urllib.parse.parse_qs(u.query).items()}
        path = u.path
        try:
            if not path.startswith("/api/"):
                return self.static(path)
            for (m, pat), fn in ROUTES:
                if m != method:
                    continue
                mt = re.fullmatch(pat, path)
                if mt:
                    res = fn(self, qs, *mt.groups())
                    if res is not None:
                        self.send_json(res)
                    return
            self.send_json({"error": "route inconnue"}, 404)
        except Exception as e:
            if self._commencee:
                # Reponse deja partie : une seconde se melangerait a la premiere. Page fermee entre-temps : sans importance.
                self.close_connection = True
                if not isinstance(e, (ConnectionError, TimeoutError)):
                    APP.log(f"Réponse interrompue {path} : {e}")
                return
            if isinstance(e, (ValueError, RuntimeError, FileNotFoundError)):
                return self.send_json({"error": str(e)}, 400)
            APP.log(f"Erreur API {path} : {e}")
            self.send_json({"error": str(e), "trace": traceback.format_exc(limit=4)}, 500)

    def static(self, path):
        if path in ("/", ""):
            path = "/index.html"
        p = (config.UI_DIR / path.lstrip("/")).resolve()
        if not p.is_relative_to(config.UI_DIR.resolve()) or not p.is_file():
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        ctype = "application/manifest+json" if p.suffix == ".webmanifest" else mimetypes.guess_type(str(p))[0] or "application/octet-stream"
        if ctype.startswith("text/") or ctype in ("application/javascript",):
            ctype += "; charset=utf-8"
        # Contenu relu et empreinte recalculee a chaque demande (moins d'1 ms) : une mise a jour se voit aussitot.
        body = p.read_bytes()
        if p.suffix == ".html":
            body = avec_empreintes(body)
        empreinte = hashlib.sha256(body).hexdigest()[:32]
        # Adresse qui porte l'empreinte exacte du contenu : le navigateur le garde sans plus rien demander.
        fige = urllib.parse.urlparse(self.path).query == "e=" + empreinte[:16]
        texte = ctype.startswith("text/") or "json" in ctype
        packed = texte and len(body) >= 1400 and self._gzip_accepte()
        etag = f'"{empreinte}-gz"' if packed else f'"{empreinte}"'
        connues = [x.strip().removeprefix("W/") for x in self.headers.get("If-None-Match", "").split(",")]
        meme = etag in connues
        self.send_response(304 if meme else 200)
        self.send_header("ETag", etag)
        self.send_header("Cache-Control", "private, max-age=31536000, immutable" if fige else "private, no-cache")
        if texte:
            self.send_header("Vary", "Accept-Encoding")
        if meme:
            return self.end_headers()
        if packed:
            garde = _paquets.get(p)
            if not garde or garde[0] != empreinte:
                garde = _paquets[p] = (empreinte, gzip.compress(body, compresslevel=6, mtime=0))
            body = garde[1]
            self.send_header("Content-Encoding", "gzip")
        self.send_header("Content-Type", ctype)
        if p.suffix == ".html":
            self.send_header("Content-Security-Policy", "frame-ancestors 'self'")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def avec_empreintes(page):
    """Ajoute a chaque fichier de l'interface cite par une page l'empreinte de son contenu (« app.js?e=… »)."""
    def adresse(m):
        f = config.UI_DIR / m[2].decode()
        if not f.is_file():
            return m[0]
        return m[1] + m[2] + b"?e=" + hashlib.sha256(f.read_bytes()).hexdigest()[:16].encode() + b'"'
    return re.sub(rb'(<(?:script|link)\b[^>]*?\b(?:src|href)=")([\w-]+\.(?:js|css|png))(?:\?v=\d+)?"', adresse, page)


ROUTES = []


def route(method, pattern):
    def deco(fn):
        ROUTES.append(((method, "/api" + pattern), fn))
        return fn
    return deco


def _bilan_nuit():
    try:
        b = json.loads(R.BILAN_NUIT.read_text(encoding="utf-8"))
        return None if b.get("vu") else b
    except Exception:
        return None


@route("POST", "/nuit/vu")
def _nuit_vu(h, qs):
    b = _bilan_nuit()
    if b:
        b["vu"] = True
        R.BILAN_NUIT.write_text(json.dumps(b, ensure_ascii=False), encoding="utf-8")
    return {"ok": True}


@route("GET", "/ping")
def _ping(h, qs):
    return {"app": "labo-llm", "version": VERSION}


@route("GET", "/system")
def _system(h, qs):
    v = dict(APP.system())
    v["remote"] = {**distant.status(), "me": bool(getattr(h, "remote", False))}
    if getattr(h, "remote", False):
        st = dict(v["settings"])
        st["remote_code"] = "••••"
        st["judge"] = {**(st.get("judge") or {}), "api_key": "••••" if (st.get("judge") or {}).get("api_key") else ""}
        v["settings"] = st
    return v


@route("GET", "/live")
def _live(h, qs):
    v = APP.live(float(qs.get("t", 0)), int(qs.get("log", 0)),
                 detached=not getattr(h, "remote", False) and qs.get("hub") != "1")
    if CONV is not None and (not getattr(h, "remote", False) or config.load_settings().get("remote_chat")):
        v["conv"] = CONV.resume()
    return v


@route("GET", "/godot-256k")
def _godot_context(h, qs):
    from . import godot_report
    campaign = None if getattr(h, "remote", False) else godot_report.latest()
    return {"campaign": campaign}


@route("GET", "/hub/status")
def _hub_status(h, qs):
    status = APP.hub_status(keep=qs.get("garder") == "1")
    if not getattr(h, "remote", False):
        # État léger pour la zone de notification, sans charger le contenu du fil.
        status["fil"] = {"etat": "arrete", "occupe": False, "gen": 0, "fin": 0}
        conv = CONV
        if conv is not None:
            with conv.lock:
                status["fil"] = {"etat": conv.etat, "occupe": conv.occupe,
                                 "gen": conv.gen, "fin": conv.fin_reponse}
    return status


@route("POST", "/ui/goto")
def _ui_goto(h, qs):
    """Le hub demande d'afficher une page (ex. "run/3") dans la fenetre deja ouverte."""
    page = str(h.body().get("page") or "").strip().lstrip("#/")
    if not re.fullmatch(r"[\w%.\-/:]*", page):
        raise ValueError("page invalide")
    APP.goto = page
    return {"window": APP.window_open()}


@route("GET", "/server")
def _server(h, qs):
    return {**serveur.server_info(), "tuner": APP.tuner.status()}


@route("POST", "/server/use")
def _server_use(h, qs):
    m = gguf.find(h.body().get("key") or "")
    if not m:
        raise ValueError("modèle introuvable")
    return {"key": serveur.use_for_server(m["path"], APP.log)}


@route("POST", "/server/tune")
def _server_tune(h, qs):
    b = h.body()
    return APP.tuner.start(b.get("key") or "", b.get("ctx") or serveur.server_info()["ctx"], bool(b.get("stop_hub")),
                           APP.runner.busy())


@route("POST", "/server/tune/cancel")
def _server_tune_cancel(h, qs):
    APP.tuner.cancel()
    return {"ok": True}


@route("GET", "/hf/search")
def _hf_search(h, qs):
    res = hf.search(q=qs.get("q", ""), author=qs.get("author", ""), task=qs.get("task", ""),
                    sort=qs.get("sort", "downloads"), limit=int(qs.get("limit", 60)),
                    gguf_only=qs.get("gguf", "1") == "1", tags=[t for t in qs.get("tags", "").split(",") if t],
                    url=qs.get("next"))
    if qs.get("llm", "1") == "1":
        res["hidden"] = len([i for i in res["items"] if not hf.is_llm(i)])
        res["items"] = [i for i in res["items"] if hf.is_llm(i)]
    hf.enrich_fit(res["items"])
    loc = gguf.scan()
    local = {m.get("repo") for m in loc if m.get("repo")}
    guesses = [(m["repo_guess"], m["alias"].lower()) for m in loc if m.get("repo_guess")]
    for it in res["items"]:
        stem = re.sub(r"[-_]gguf$", "", it["name"].lower())
        it["installed"] = it["id"] in local or any(
            a == it["author"].lower() and (al == stem or al.startswith(stem + "-") and re.match(r"(ud-)?(i?q\d|f16|bf16|f32|mxfp4|tq\d)", al[len(stem) + 1:]))
            for a, al in guesses)
    return res


@route("GET", "/hf/model")
def _hf_model(h, qs):
    return hf.model(qs["repo"])


@route("GET", "/downloads")
def _dl_list(h, qs):
    return APP.downloads.list()


@route("POST", "/downloads")
def _dl_add(h, qs):
    b = h.body()
    return APP.downloads.add(b["repo"], b["variant"], b.get("mmproj"), b.get("alias"))


@route("POST", r"/downloads/(\d+)/(pause|resume|cancel|remove)")
def _dl_action(h, qs, did, action):
    getattr(APP.downloads, action)(int(did))
    return {"ok": True}


@route("GET", "/local")
def _local(h, qs):
    models = gguf.scan()
    runs = db.q("SELECT model_key, COUNT(*) n, MAX(finished) last FROM runs WHERE status='terminé' GROUP BY model_key")
    by = {r["model_key"]: r for r in runs}
    mach = sysinfo.machine()
    srv = serveur.server_info()
    prefs = capabilities.read()
    for m in models:
        capabilities.describe(m, prefs)
        m["runs"] = (by.get(m["key"]) or {}).get("n", 0)
        k = serveur.server_key(m["path"])
        m["server_key"] = k
        m["server_current"] = bool(k and k == srv["model"])
        m["server_builtin"] = bool(k and k in ("q4", "uncensored"))
        m["server_profiles"] = srv["profiles"].get(Path(m["path"]).parent.name.lower()) if k else None
        m["fit"] = sysinfo.fit(m.get("bytes") or 0, m.get("params_b"), m.get("active_b"), mach)
    return models


@route("POST", "/capabilities")
def _capabilities(h, qs):
    body = h.body()
    key = body.pop("key", None)
    if not isinstance(key, str) or not key or not body:
        raise ValueError("Indiquez le modèle et la fonction à modifier")
    return capabilities.configure(key, body)


@route("POST", "/local/delete")
def _local_delete(h, qs):
    b = h.body()
    m = gguf.find(b["key"])
    if not m:
        raise ValueError("modèle introuvable")
    if m.get("used_by_hub") and not b.get("force"):
        raise ValueError("ce modèle est utilisé par le hub (Claude Code sur Qwen / Atelier) : suppression refusée")
    if APP.engine.running() and (APP.engine.model or {}).get("key") == m["key"]:
        APP.engine.stop()
    folder = Path(m["folder"])
    others = [p for p in folder.glob("*.gguf") if str(p) not in m["parts"] and "mmproj" not in p.name.lower()]
    target = m["parts"] if others else [str(folder)]
    ps = "Add-Type -AssemblyName Microsoft.VisualBasic; " + "; ".join(
        ("[Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory('{0}','OnlyErrorDialogs','SendToRecycleBin')"
         if Path(t).is_dir() else
         "[Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile('{0}','OnlyErrorDialogs','SendToRecycleBin')"
         ).format(t.replace("'", "''")) for t in target)
    r = subprocess.run(["powershell", "-NoProfile", "-Command", ps], capture_output=True, text=True,
                       creationflags=NO_WINDOW, timeout=300)
    if r.returncode != 0:
        raise RuntimeError("suppression impossible : " + (r.stderr or r.stdout)[-400:])
    APP.log(f"Modèle envoyé à la corbeille : {m['name']}")
    return {"ok": True}


@route("POST", "/open")
def _open(h, qs):
    b = h.body()
    p = Path(b["path"])
    allowed = [config.MODELS_DIR, config.DATA_DIR, config.LLAMA_DIR, config.APP_DIR] + config.model_dirs()
    if not any(str(p.resolve()).lower().startswith(str(a.resolve()).lower()) for a in allowed if a.exists()):
        raise ValueError("dossier non autorisé")
    if p.is_file():
        subprocess.Popen(["explorer", "/select,", str(p)])
    else:
        subprocess.Popen(["explorer", str(p)])
    return {"ok": True}


@route("GET", "/suites")
def _suites(h, qs):
    return S.all_suites()


@route("POST", "/suites")
def _suite_save(h, qs):
    return S.save_user(h.body())


@route("DELETE", r"/suites/([\w-]+)")
def _suite_del(h, qs, sid):
    S.delete_user(sid)
    return {"ok": True}


@route("POST", "/jobs")
def _jobs(h, qs):
    b = h.body()
    return {"runs": APP.runner.submit(b.get("models") or [], b.get("suites") or [], b.get("options") or {},
                                      b.get("tag", ""))}


@route("POST", r"/jobs/(\d+)/cancel")
def _job_cancel(h, qs, rid):
    APP.runner.cancel(int(rid))
    return {"ok": True}


@route("POST", "/jobs/cancel_all")
def _job_cancel_all(h, qs):
    APP.runner.cancel_all()
    return {"ok": True}


@route("GET", "/runs")
def _runs(h, qs):
    return db.list_runs()


@route("GET", r"/runs/(\d+)")
def _run(h, qs, rid):
    view = qs.get("view")
    if view in ("progress", "review", "compare"):
        return db.result_view(rid, view)
    r = db.get_run(int(rid))
    if not r:
        raise ValueError("exécution introuvable")
    return r


@route("DELETE", r"/runs/(\d+)")
def _run_del(h, qs, rid):
    APP.runner.delete(int(rid))
    return {"ok": True}


@route("POST", r"/runs/(\d+)/tag")
def _run_tag(h, qs, rid):
    db.update_run(int(rid), tag=h.body().get("tag", ""))
    return {"ok": True}


@route("GET", "/leaderboard")
def _lb(h, qs):
    return APP.leaderboard(qs.get("mode", "latest"))


@route("GET", "/export.csv")
def _export_csv(h, qs):
    buf = io.StringIO()
    w = csv.writer(buf, delimiter=";")
    sids = [s["id"] for s in S.all_suites()]
    w.writerow(["modèle", "quantification", "taille_go", "params_b", "score"] + [f"score_{s}" for s in sids] +
               ["llama_bench_pp", "llama_bench_tg", "ecriture_tps", "lecture_tps", "premier_jeton_s", "vram_pic_go",
                "chargement_s", "executions"])
    for r in APP.leaderboard(qs.get("mode", "latest")):
        s = r["summary"]
        f = lambda v: "" if v is None else (f"{v:.2f}".replace(".", ",") if isinstance(v, float) else v)
        w.writerow([r["model_name"], r["quant"] or "", f((r["size_bytes"] or 0) / 2**30), f(r["params_b"]), f(s.get("score"))] +
                   [f((s["by_suite"].get(x) or {}).get("score")) for x in sids] +
                   [f(s.get("bench_pp")), f(s.get("bench_tg")), f(s.get("tg")), f(s.get("pp")), f(s.get("ttft")),
                    f(s.get("vram_peak")), f(s.get("load_time")), " ".join(map(str, r["runs"]))])
    h.send_bytes(("﻿" + buf.getvalue()).encode("utf-8"), "text/csv; charset=utf-8", "labo-llm-classement.csv")


@route("GET", r"/runs/(\d+)/export.json")
def _export_run(h, qs, rid):
    r = db.get_run(int(rid))
    if not r:
        raise ValueError("exécution introuvable")
    h.send_bytes(json.dumps(r, ensure_ascii=False, indent=1, default=_json_default).encode("utf-8"),
                 "application/json", f"labo-llm-execution-{rid}.json")


@route("GET", "/engine")
def _engine(h, qs):
    return APP.engine.status()


@route("POST", "/engine/start")
def _engine_start(h, qs):
    if APP.runner.busy():
        raise ValueError("des tests sont en cours : le bac à sable attend la fin de la file")
    b = h.body()
    m = R.resolve_model({"kind": "local", "key": b["key"]})
    opts = dict(R.DEFAULT_OPTIONS)
    opts.update(b.get("options") or {})
    if opts["mmproj"] and not m.get("mmproj"):
        raise ValueError("Vision indisponible ou désactivée pour ce modèle")
    if not opts.get("ctx"):
        opts["ctx"] = min(int(config.load_settings()["default_ctx"]), int(m.get("ctx_train") or 10**9))
    threading.Thread(target=lambda: _safe(lambda: APP.engine.start(m, opts)), daemon=True).start()
    return {"ok": True}


def _safe(fn):
    try:
        fn()
    except Exception as e:
        APP.log(f"✖ {e}")


@route("POST", "/engine/stop")
def _engine_stop(h, qs):
    if APP.runner.current:
        raise ValueError("des tests utilisent le moteur")
    APP.engine.stop()
    return {"ok": True}


def _has_images(messages):
    count = size = 0
    for m in messages:
        if not isinstance(m, dict):
            raise ValueError("Message incorrect")
        parts = m.get("content")
        if isinstance(parts, str):
            continue
        if not isinstance(parts, list):
            raise ValueError("Contenu incorrect")
        for part in parts:
            if not isinstance(part, dict):
                raise ValueError("Contenu incorrect")
            if part.get("type") == "text" and isinstance(part.get("text"), str):
                continue
            image = part.get("image_url")
            url = image.get("url") if isinstance(image, dict) else None
            if (part.get("type") != "image_url" or not isinstance(url, str)
                    or not url.startswith(("data:image/jpeg;base64,", "data:image/png;base64,"))):
                raise ValueError("Seules les images locales JPEG et PNG sont acceptées")
            count += 1
            size += len(url)
    if count > 4 or size > 8 * 1024 * 1024:
        raise ValueError("Limite de quatre images et 8 Mo par envoi")
    return bool(count)


@route("POST", "/chat")
def _chat(h, qs):
    b = h.body()
    target = b.get("target") or {"kind": "engine"}
    images = _has_images(b["messages"])
    if images and target.get("kind") not in ("hub", "engine"):
        raise ValueError("Les photos sont réservées aux modèles locaux")
    payload = {"messages": b["messages"], "temperature": float(b.get("temperature", 0.7)),
               "max_tokens": int(b.get("max_tokens", 1024))}
    if target["kind"] == "engine":
        if not APP.engine.running():
            raise ValueError("aucun modèle chargé dans le bac à sable")
        if target.get("key") and target["key"] != APP.engine.status().get("key"):
            raise ValueError("Le modèle chargé a changé. Vérifiez le choix dans Réglages.")
        if images and not APP.engine.status().get("vision"):
            raise ValueError("Activez Vision et rechargez le modèle pour joindre une image")
        base, key = APP.engine.base + "/v1", ""
        payload["model"] = "labo-test"
        if b.get("thinking") is False:
            payload["chat_template_kwargs"] = {"enable_thinking": False}
    else:
        if images and not sysinfo.hub_server().get("vision"):
            raise ValueError("Le serveur Qwen actif ne prend pas en charge les images")
        m = R.resolve_model(target)
        if target["kind"] == "hub" and target.get("model_path") and m["key"] != "hub:" + Path(target["model_path"]).name.lower():
            raise ValueError("Qwen a changé de modèle. Vérifiez le choix dans Réglages.")
        base, key = m["url"], m.get("api_key", "")
        payload["model"] = m["model"]
    return eng.chat(base, payload, key, timeout=600)


@route("POST", "/endpoint/models")
def _ep_models(h, qs):
    b = h.body()
    return {"models": eng.list_remote_models(b["url"], b.get("api_key", ""))}


@route("POST", "/settings")
def _settings(h, qs):
    b = h.body()
    if "hf_token" in b and str(b["hf_token"]).startswith("••••"):
        b.pop("hf_token")
    APP._sys_cache = (0, None)
    before = config.load_settings()
    s = config.save_settings(b)
    if "remote_enabled" in b and bool(b["remote_enabled"]) != bool(before.get("remote_enabled")):
        if not b["remote_enabled"]:
            distant.forget_sessions()
        distant.start(Server, Handler, APP.log)
    return {"ok": True, "has_token": bool(s.get("hf_token")), "remote": distant.status()}


@route("POST", "/remote/code")
def _remote_code(h, qs):
    code = distant.new_code()
    APP._sys_cache = (0, None)
    config.save_settings({"remote_code": code})
    distant.forget_sessions()
    APP.log("Nouveau code d'accès téléphone : les téléphones connectés doivent le saisir à nouveau")
    return {"code": code}


@route("GET", "/remote/appareils")
def _remote_appareils(h, qs):
    return {"appareils": distant.appareils()}


@route("POST", "/remote/revoquer")
def _remote_revoquer(h, qs):
    distant.revoquer(str(h.body().get("id") or ""))
    APP.log("Un téléphone a été retiré : il devra saisir le code à nouveau")
    return {"appareils": distant.appareils()}


@route("POST", "/remote/qr")
def _remote_qr(h, qs):
    """QR code pour l'iPhone : l'adresse du Labo avec le code d'acces apres # (jamais envoye au serveur, lu par la
    page de connexion qui se connecte seule). Sur le PC seulement (POST /api/remote/ est bloque au telephone)."""
    u = distant.url()
    if not u:
        raise RuntimeError("accès téléphone fermé ou Tailscale absent")
    s = config.load_settings()
    lien = f"{u}/#code={s.get('remote_code') or ''}" + ("&p=conv" if s.get("remote_chat") else "")
    return {"url": lien, "lignes": ["".join("1" if c else "0" for c in l) for l in qr.matrice(lien)], "svg": qr.svg(lien)}


# ---------- conversations avec Qwen (page « Conversations », surtout pour le telephone) ----------
CONV = None


def _conv(h):
    global CONV
    if getattr(h, "remote", False) and not config.load_settings().get("remote_chat"):
        raise RuntimeError("Conversations depuis le téléphone non autorisées : interrupteur dans le hub (Applis & réglages)")
    if CONV is None:
        CONV = conversations.Conversation(APP.log)
    return CONV


_audit_slot = threading.Lock()


@route("POST", "/workspace/audit")
def _workspace_audit(h, qs):
    from . import suivi
    import sys
    if getattr(h, "remote", False) or h.headers.get("Origin") not in (
            f"http://127.0.0.1:{config.APP_PORT}", f"http://localhost:{config.APP_PORT}"):
        raise ValueError("Contrôle disponible sur le PC du Hub uniquement.")
    body = h.body()
    ident = suivi.string(body.get("id"), 20, True)
    with suivi.LOCK:
        row = suivi.read().get(ident) or {}
    url = suivi.preview_url(row.get("preview", ""))
    if not url or url != body.get("url") or suivi.key(row["dossier"]) != ident:
        raise ValueError("Enregistre d’abord la page de ce projet.")
    width, height = (390, 844) if body.get("mobile") is True else (1280, 800)
    if not _audit_slot.acquire(blocking=False):
        raise ValueError("Une vérification est déjà en cours.")
    try:
        args = dict(url=url, width=width, height=height, audit=True)
        helper = config.HUB_DIR / "Qwen pour Claude" / "code-mode" / "capture.py"
        proc = subprocess.run([sys.executable, "-I", "-B", str(helper)],
                              input=json.dumps(args).encode(), capture_output=True, timeout=36,
                              creationflags=NO_WINDOW)
        if proc.returncode:
            raise ValueError("Page inaccessible. Vérifie le serveur local et son adresse.")
        return json.loads(proc.stdout)
    except subprocess.TimeoutExpired:
        raise ValueError("Le contrôle a dépassé le délai de 36 secondes.") from None
    finally:
        _audit_slot.release()


@route("GET", r"/workspace/context/([0-9a-f]{20})")
def _workspace_context(h, qs, ident):
    from . import suivi
    _conv(h)
    data = suivi.context(ident)
    return {"context": data, "block": suivi.memory_block(data, "" if data else "reset")}


@route("GET", "/workspace")
def _workspace(h, qs):
    from . import suivi
    _conv(h)
    return {"projects": suivi.listing(), "local": not getattr(h, "remote", False),
            "parent": str(suivi.PARENT) if not getattr(h, "remote", False) else ""}


@route("POST", "/workspace")
def _workspace_change(h, qs):
    from . import suivi
    _conv(h)
    return suivi.change(h.body(), getattr(h, "remote", False))


@route("GET", "/conv/projects")
def _conv_projects(h, qs):
    _conv(h)
    return {"projets": conversations.projets()}


@route("GET", r"/conv/image/([a-f0-9]{32})")
def _conv_image(h, qs, key):
    conv = _conv(h)
    with conv.lock:
        image = conv.visuels.cache.get(key) or conv.images_modifs.cache.get(key)
    if not image:
        h.send_error(404)
        return
    mime, data = image
    h.send_response(200)
    h.send_header("Content-Type", mime)
    ext = mime.split("/")[1]
    h.send_header("Content-Disposition", f'inline; filename="image-{key[-8:]}.{ext}"')
    h.send_header("Content-Length", str(len(data)))
    h.send_header("Cache-Control", "private, no-store")
    h.send_header("X-Content-Type-Options", "nosniff")
    h.send_header("Cross-Origin-Resource-Policy", "same-origin")
    h.end_headers()
    h.wfile.write(data)


@route("GET", "/conv/state")
def _conv_state(h, qs):
    return _conv(h).state(int(qs.get("v") or 0))


@route("GET", "/conv/flux")
def _conv_flux(h, qs):
    """La discussion en continu : un evenement des que quelque chose change, avec seulement le texte ajoute."""
    chat = _conv(h)
    flux = conversations.Flux(chat, int(h.headers.get("Last-Event-ID") or qs.get("v") or 0))
    distance = getattr(h, "remote", False)
    h.close_connection = True
    h.send_response(200)
    h.send_header("Content-Type", "text/event-stream; charset=utf-8")
    h.send_header("Connection", "close")
    h.send_header("Cache-Control", "no-store")
    h.end_headers()
    vie = controle = time.monotonic()
    while CONV is chat:
        now = time.monotonic()
        if distance and now - controle > 2:
            controle = now
            # telephone retire, code change ou discussions fermees au telephone : le flux s'arrete aussi
            if not distant.session_ok(h.headers.get("Cookie")) or not config.load_settings().get("remote_chat"):
                return
        d = flux.suivant()
        if d is not None:
            h.wfile.write(f"id: {d['v']}\ndata: {json.dumps(d, ensure_ascii=False, default=_json_default)}\n\n".encode("utf-8"))
            vie = now
        elif now - vie > 8:
            h.wfile.write(b"event: vie\ndata: 1\n\n")
            vie = now
        time.sleep(0.05 if chat.occupe else 0.2)


@route("POST", "/conv/open")
def _conv_open(h, qs):
    b = h.body()
    _conv(h).open(b.get("dossier"), b.get("id") or None, distant=getattr(h, "remote", False))
    return {"ok": True}


@route("POST", "/conv/send")
def _conv_send(h, qs):
    b = h.body()
    chat = _conv(h)
    if b.get("project"):
        from . import suivi
        if b["project"] != suivi.key(chat.dossier) or chat.occupe or not chat.code_mode:
            raise ValueError("Le projet actif a changé ou la conversation est occupée.")
    chat.send(b.get("text"), b.get("images"), b.get("files"), distant=getattr(h, "remote", False))
    return {"ok": True}


@route("POST", "/conv/file")
def _conv_file(h, qs):
    if _conv(h).etat != "pret":
        raise ValueError("Attends que Qwen soit prêt pour joindre un fichier.")
    return pieces.recevoir(h.rfile, int(h.headers.get("Content-Length") or 0), urllib.parse.unquote(h.headers.get("X-Nom") or ""))


@route("POST", "/lecture/installer")
def _lecture_installer(h, qs):
    _conv(h)
    pieces.installer(h.body().get("cle"))
    return {"ok": True}


@route("GET", "/lecture/etat")
def _lecture_etat(h, qs):
    _conv(h)
    return pieces.avancement()


@route("POST", "/conv/permission")
def _conv_perm(h, qs):
    b = h.body()
    if b.get("rep") not in ("oui", "toujours", "non"):
        raise ValueError("réponse inconnue")
    _conv(h).permission(int(b.get("item")), b["rep"])
    return {"ok": True}


# fichiers modifies par Qwen (modifs.py) ; tour = -1 : depuis le debut de la discussion
@route("GET", "/conv/modifs")
def _conv_modifs(h, qs):
    return _conv(h).modifs_version(int(qs.get("tour") or 0))


@route("GET", "/conv/modifs/fichier")
def _conv_modifs_fichier(h, qs):
    return _conv(h).modifs_fichier(int(qs.get("tour") or 0), qs.get("chemin") or "")


@route("GET", "/conv/modifs/page")
def _conv_modifs_page(h, qs):
    return _conv(h).modifs_page(int(qs.get("tour") or 0), qs.get("chemin") or "")


@route("POST", "/conv/modifs/annuler")
def _conv_modifs_annuler(h, qs):
    b = h.body()
    return _conv(h).modifs_annuler(int(b.get("tour")), str(b.get("chemin") or ""), b.get("retablir") is True)


@route("POST", "/conv/interrupt")
def _conv_interrupt(h, qs):
    _conv(h).interrupt()
    return {"ok": True}


@route("POST", "/conv/close")
def _conv_close(h, qs):
    _conv(h).close()
    return {"ok": True}


@route("GET", r"/runs/(\d+)/log")
def _run_log(h, qs, rid):
    r = db.get_run(int(rid))
    if not r:
        raise ValueError("exécution introuvable")
    p = Path((r.get("summary") or {}).get("log") or "")
    if not p.name or not p.exists():
        raise ValueError("journal llama-server non disponible pour cette exécution")
    lines = p.read_text(encoding="utf-8", errors="replace").splitlines()
    return {"path": str(p), "text": "\n".join(lines[-400:])}


@route("POST", "/judge/test")
def _judge_test(h, qs):
    from . import evaluators
    s, d = evaluators.ev_judge({"type": "judge", "criteria": "exactitude"}, "Paris est la capitale de la France.",
                               prompt="Quelle est la capitale de la France ?")
    if s is None:
        raise ValueError(d)
    return {"score": s, "detail": d}


@route("POST", "/hub/stop")
def _hub_stop(h, qs):
    if not h.body().get("confirm"):
        raise ValueError("confirmation manquante")
    return {"output": R.hub_stop(APP.log)}


@route("POST", "/quit")
def _quit(h, qs):
    APP.log("Fermeture demandée")
    threading.Thread(target=shutdown, daemon=True).start()
    return {"ok": True}


HTTPD = None


def shutdown():
    time.sleep(0.4)
    try:
        APP.runner.cancel_all()
        APP.engine.stop()
        if CONV:
            CONV.close()
    finally:
        os._exit(0)


def watchdog():
    """Ferme le Labo quand la fenetre est fermee depuis quelques minutes et que rien ne tourne."""
    while True:
        time.sleep(20)
        mins = float(config.load_settings().get("auto_quit_minutes") or 0)
        if mins <= 0 or config.load_settings().get("remote_enabled"):
            continue
        idle = time.time() - max(APP.last_ping, APP.hub_seen)
        if idle > mins * 60 and not APP.runner.busy() and not APP.downloads.active() and not APP.tuner.active() \
                and not (CONV and CONV.etat in ("preparation", "pret")):
            APP.log("Fenêtre fermée et rien en cours : arrêt automatique")
            shutdown()


class Server(ThreadingHTTPServer):
    daemon_threads = True
    # Sous Windows, SO_REUSEADDR laisse deux Labo ecouter sur le meme port : les pages iraient a l'un ou a l'autre.
    allow_reuse_address = os.name != "nt"
    # Le Hub et le téléphone ouvrent chacun plusieurs connexions au démarrage.
    request_queue_size = 64

    def handle_error(self, request, client_address):
        import sys
        if isinstance(sys.exc_info()[1], (ConnectionResetError, ConnectionAbortedError, BrokenPipeError, TimeoutError)):
            return          # fenetre fermee ou rechargee pendant une reponse : sans importance
        super().handle_error(request, client_address)


def serve():
    global APP, HTTPD
    # Le port d'abord : un second Labo s'arrete ici, avant de marquer « interrompus » les tests en cours du premier.
    HTTPD = Server((config.APP_HOST, config.APP_PORT), Handler)
    APP = App()
    threading.Thread(target=watchdog, daemon=True).start()
    threading.Thread(target=lambda: distant.start(Server, Handler, APP.log), daemon=True).start()
    threading.Thread(target=distant.keeper, args=(Server, Handler, APP.log), daemon=True).start()
    HTTPD.serve_forever()
