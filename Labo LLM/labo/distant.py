"""Acces au Labo depuis le telephone par Tailscale (reseau prive des appareils de l'utilisateur).

Un second serveur ecoute uniquement sur l'adresse Tailscale du PC (100.x.y.z), jamais sur le reseau local ni sur
Internet. Il demande un code d'acces (reglages du Labo), puis enregistre l'appareil et pose un cookie de session.
Le telephone n'a droit qu'aux routes de PERMIS : une route ajoutee au Labo lui est fermee tant qu'elle n'y est pas.
Restent au PC : reglages, appareils, suites personnalisees (elles peuvent executer du code), ouvrir un dossier, quitter.
"""
import hashlib
import hmac
import json
import os
import re
import secrets
import subprocess
import threading
import time
from pathlib import Path

from . import config

TAILSCALE_EXE = Path(r"C:\Program Files\Tailscale\tailscale.exe")
NO_WINDOW = 0x08000000
COOKIE = "labo_session"
SESSION_DAYS = 30

# Seules routes ouvertes au telephone. Tout le reste est refuse.
PERMIS = {
    "GET": re.compile("/api/(?:" + "|".join((
        "ping", "system", "live", "godot-256k", "hub/status", "server", "hf/search", "hf/model", "downloads", "local", "suites",
        "runs", r"runs/\d+", r"runs/\d+/export\.json", r"runs/\d+/log", "leaderboard", r"export\.csv", "engine",
        "workspace", r"workspace/context/[0-9a-f]{20}", "lecture/etat",
        "conv/projects", "conv/state", "conv/flux", r"conv/image/[a-f0-9]{32}", "conv/modifs", "conv/modifs/fichier", "conv/modifs/page")) + ")"),
    "POST": re.compile("/api/(?:" + "|".join((
        "nuit/vu", "server/use", "server/tune", "server/tune/cancel", "downloads", r"downloads/\d+/(?:pause|resume|cancel|remove)",
        "capabilities", "local/delete", "jobs", r"jobs/\d+/cancel", "jobs/cancel_all", r"runs/\d+/tag", "engine/start", "engine/stop",
        "chat", "workspace", "hub/stop", "lecture/installer",
        "conv/open", "conv/send", "conv/file", "conv/permission", "conv/modifs/annuler", "conv/interrupt", "conv/close")) + ")"),
    "DELETE": re.compile(r"/api/runs/\d+"),
}
APPAREILS = config.DATA_DIR / "telephones.json"     # jamais le jeton, seulement son empreinte

_lock = threading.Lock()
_ecoute = threading.RLock()     # ouverture et fermeture de l'acces : demarrage, reglages et surveillance se croisent
_appareils = None       # telephones enregistres, lus une fois
_fails = {}             # adresse -> [nombre, debut]
STATE = {"running": False, "ip": None, "dns": None, "port": config.APP_PORT, "error": None}
_httpd = None


def new_code():
    return "".join(secrets.choice("0123456789") for _ in range(8))


def _ts(*args):
    if not TAILSCALE_EXE.exists():
        raise RuntimeError("Tailscale n'est pas installé sur ce PC")
    r = subprocess.run([str(TAILSCALE_EXE), *args], capture_output=True, text=True, timeout=8, creationflags=NO_WINDOW)
    if r.returncode:
        raise RuntimeError((r.stderr or r.stdout or "tailscale en erreur").strip().splitlines()[0])
    return r.stdout


def tailscale_info():
    ip = _ts("ip", "-4").strip().splitlines()[0].strip()
    dns = None
    try:
        dns = (json.loads(_ts("status", "--json")).get("Self") or {}).get("DNSName", "").rstrip(".") or None
    except Exception:
        pass
    return ip, dns


def url():
    if not STATE["running"]:
        return None
    return f"http://{STATE['dns'] or STATE['ip']}:{STATE['port']}"


def status():
    s = config.load_settings()
    return {**STATE, "enabled": bool(s.get("remote_enabled")), "url": url()}


# -- appareils et sessions -----------------------------------------------------------------------------------------
def _liste():
    """Appareils encore valables. A appeler avec _lock."""
    global _appareils
    if _appareils is None:
        try:
            lus = json.loads(APPAREILS.read_text(encoding="utf-8"))
            _appareils = [a for a in lus if isinstance(a, dict) and all(isinstance(a.get(k), str) for k in ("id", "nom", "empreinte"))
                          and all(isinstance(a.get(k), (int, float)) for k in ("cree", "vu", "expire"))]
        except (OSError, ValueError, TypeError):
            _appareils = []
    now = time.time()
    if any(a["expire"] <= now for a in _appareils):
        _appareils = [a for a in _appareils if a["expire"] > now]
        _garder()
    return _appareils


def _garder():
    tmp = APPAREILS.with_suffix(".tmp")
    tmp.write_text(json.dumps(_appareils, ensure_ascii=False, indent=1), encoding="utf-8")
    os.replace(tmp, APPAREILS)


def _empreinte(jeton):
    return hashlib.sha256(jeton.encode("utf-8", "replace")).hexdigest()


def nom_appareil(agent):
    """Nom lisible tire du navigateur : « iPhone », « Android · Chrome »…"""
    a = str(agent or "")
    genre = next((n for cle, n in (("iPhone", "iPhone"), ("iPad", "iPad"), ("Android", "Android"), ("Macintosh", "Mac"),
                                   ("Windows", "PC Windows"), ("Linux", "Linux")) if cle in a), "Appareil")
    nav = next((n for cle, n in (("Edg", "Edge"), ("Firefox", "Firefox"), ("FxiOS", "Firefox"), ("CriOS", "Chrome"), ("Chrome", "Chrome")) if cle in a), "")
    return genre + (f" · {nav}" if nav else "")


def appareils():
    with _lock:
        return [{k: a[k] for k in ("id", "nom", "cree", "vu", "expire")} for a in sorted(_liste(), key=lambda a: -a["vu"])]


def revoquer(ident):
    """Telephone perdu ou prete : lui seul doit saisir le code a nouveau."""
    global _appareils
    with _lock:
        reste = [a for a in _liste() if a["id"] != ident]
        if len(reste) == len(_appareils):
            raise ValueError("appareil déjà retiré")
        _appareils = reste
        _garder()


def check_code(addr, code, agent=""):
    now = time.time()
    with _lock:
        n, t0 = _fails.get(addr, [0, now])
        if now - t0 > 900:
            n, t0 = 0, now
        if n >= 5:
            raise PermissionError(f"trop d'essais : réessayez dans {int((900 - (now - t0)) / 60) + 1} min")
        good = str(config.load_settings().get("remote_code") or "")
        if good and hmac.compare_digest(str(code).strip(), good):
            _fails.pop(addr, None)
            tok = secrets.token_urlsafe(32)
            _liste().append({"id": secrets.token_hex(6), "nom": nom_appareil(agent), "empreinte": _empreinte(tok),
                             "cree": now, "vu": now, "expire": now + SESSION_DAYS * 86400})
            _garder()
            return tok
        _fails[addr] = [n + 1, t0]
    time.sleep(1.0)
    raise PermissionError("code incorrect")


def session_ok(cookie_header):
    tok = None
    for part in (cookie_header or "").split(";"):
        k, _, v = part.strip().partition("=")
        if k == COOKIE:
            tok = v
    if not tok:
        return False
    e = _empreinte(tok)
    with _lock:
        for a in _liste():
            if hmac.compare_digest(a["empreinte"], e):
                if time.time() - a["vu"] > 600:
                    a["vu"] = time.time()
                    try:
                        _garder()
                    except OSError:
                        pass            # la date sera notee la prochaine fois : ne pas couper le telephone pour cela
                return True
    return False


def forget_sessions():
    """Nouveau code ou acces coupe : les telephones deja connectes doivent saisir le code a nouveau."""
    global _appareils
    with _lock:
        _appareils = []
        _garder()


LOGIN_PAGE = """<!doctype html><html lang="fr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><meta name="theme-color" content="#0D1012">
<meta name="apple-mobile-web-app-capable" content="yes"><meta name="apple-mobile-web-app-title" content="HUB IA"><meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<link rel="manifest" href="/hub.webmanifest"><link rel="apple-touch-icon" href="/icone.png"><title>HUB IA · Connexion</title>
<style>/*couleurs*/:root{--c-fond:#0D1012;--c-rail:#0A0D0F;--c-carte:#181D21;--c-trait:#2D343B;--c-bord:#414A52;--c-texte:#E9EDF0;--c-gris:#98A3AC;--c-menthe:#6FD6BB;--c-menthe-encre:#07241F;--c-corail:#F08A84}/*fin couleurs*/*{box-sizing:border-box}body{margin:0;min-height:100vh;min-height:100dvh;padding:max(16px,env(safe-area-inset-top)) max(16px,env(safe-area-inset-right)) max(16px,env(safe-area-inset-bottom)) max(16px,env(safe-area-inset-left));display:flex;align-items:center;justify-content:center;background:var(--c-fond);color:var(--c-texte);font:16px system-ui,-apple-system,sans-serif}
form{background:var(--c-carte);border:1px solid var(--c-trait);border-radius:16px;padding:28px 24px;width:min(340px,88vw)}h1{font-size:20px;margin:0 0 6px}
p{color:var(--c-gris);font-size:14px;margin:0 0 18px}input{width:100%;box-sizing:border-box;font-size:24px;letter-spacing:6px;text-align:center;padding:12px;border-radius:10px;border:1px solid var(--c-bord);background:var(--c-rail);color:var(--c-texte)}
button{margin-top:14px;width:100%;padding:13px;border:0;border-radius:10px;background:var(--c-menthe);color:var(--c-menthe-encre);font-size:16px;font-weight:600}#e{color:var(--c-corail);font-size:14px;min-height:20px;margin-top:10px}</style></head>
<body><form id="f"><h1>HUB IA</h1><p>Saisis le code affiché sur ton PC dans Applis &amp; réglages, ou scanne le QR code.</p>
<input id="c" aria-label="Code d’accès" required inputmode="numeric" autocomplete="one-time-code" maxlength="12" autofocus><button>Se connecter</button><div id="e" role="alert"></div></form>
<script>const q=new URLSearchParams(location.hash.slice(1)),qc=q.get("code")||"",qp=q.get("p")||"";
const dest="/"+(/^[a-z]+$/.test(qp)?"#/"+qp:"");if(location.hash)history.replaceState(null,"",location.pathname);
f.onsubmit=async e=>{e&&e.preventDefault();try{const r=await fetch("/api/login",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({code:c.value})});
if(r.ok)location.replace(dest);else{const d=await r.json().catch(()=>({}));document.getElementById("e").textContent=(qc?"QR code périmé ? ":"")+(d.error||"refusé");c.value="";}}catch{document.getElementById("e").textContent="Vérifie Tailscale et réessaie.";}};
if(/^[0-9A-Za-z]{4,12}$/.test(qc)){c.value=qc;f.onsubmit();}
addEventListener("hashchange",()=>location.reload());</script></body></html>"""


def make_handler(base):
    class RemoteHandler(base):
        remote = True

        def body(self):
            # options brutes de llama-server (--extra) : reservees au PC
            b = super().body()
            def strip(o):
                if isinstance(o, dict):
                    o.pop("extra_args", None)
                    for v in o.values():
                        strip(v)
                elif isinstance(o, list):
                    for v in o:
                        strip(v)
            strip(b)
            return b

        def _host_ok(self):
            h = (self.headers.get("Host") or "").lower()
            return h in {f"{x}:{STATE['port']}".lower() for x in (STATE["ip"], STATE["dns"]) if x}

        def _origin_ok(self):
            o = self.headers.get("Origin")
            return o is None or o == "http://" + (self.headers.get("Host") or "")

        def _guard(self, method):
            if not self._host_ok():
                self.send_json({"error": "hôte refusé"}, 403)
                return False
            path = self.path.split("?")[0]
            if method == "POST" and path == "/api/login":
                if not self._origin_ok():
                    self.send_json({"error": "origine refusée"}, 403)
                    return False
                try:
                    tok = check_code(self.client_address[0], self.body().get("code", ""), self.headers.get("User-Agent"))
                except PermissionError as e:
                    self.send_json({"error": str(e)}, 403)
                    return False
                body = b'{"ok": true}'
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Set-Cookie", f"{COOKIE}={tok}; Max-Age={SESSION_DAYS * 86400}; Path=/; HttpOnly; SameSite=Strict")
                self.end_headers()
                self.wfile.write(body)
                return False
            if method == "GET" and path in ("/hub.webmanifest", "/icone.png"):
                return True
            if not session_ok(self.headers.get("Cookie")):
                if path.startswith("/api/"):
                    self.send_json({"error": "connexion requise", "login": True}, 401)
                else:
                    self.send_bytes(LOGIN_PAGE.encode("utf-8"), "text/html; charset=utf-8", cache="no-store")
                return False
            if path.startswith("/api/") and not PERMIS[method].fullmatch(path):
                self.send_json({"error": "action réservée au PC (pas depuis le téléphone)"}, 403)
                return False
            return True

        def do_GET(self):
            if self._guard("GET"):
                self._dispatch("GET")

        def do_POST(self):
            if not self._origin_ok():
                return self.send_json({"error": "origine refusée"}, 403)
            if self._guard("POST"):
                self._dispatch("POST")

        def do_DELETE(self):
            if not self._origin_ok():
                return self.send_json({"error": "origine refusée"}, 403)
            if self._guard("DELETE"):
                self._dispatch("DELETE")

    return RemoteHandler


def start(server_cls, base_handler, log):
    """Demarre (ou redemarre) l'ecoute sur l'adresse Tailscale. Sans effet si l'acces est coupe dans les reglages."""
    global _httpd
    with _ecoute:
        stop()
        s = config.load_settings()
        if not s.get("remote_enabled"):
            return status()
        if not s.get("remote_code"):
            config.save_settings({"remote_code": new_code()})
        try:
            ip, dns = tailscale_info()
            httpd = server_cls((ip, STATE["port"]), make_handler(base_handler))
        except Exception as e:
            STATE.update(running=False, error=str(e))
            log(f"Accès téléphone impossible : {e}")
            return status()
        _httpd = httpd
        STATE.update(running=True, ip=ip, dns=dns, error=None)
        threading.Thread(target=httpd.serve_forever, daemon=True).start()
        log(f"Accès téléphone ouvert : {url()} (réseau Tailscale seulement)")
        return status()


def stop():
    global _httpd
    with _ecoute:
        if _httpd:
            h, _httpd = _httpd, None
            h.shutdown()            # attendu : le port doit etre libre avant une reouverture
            h.server_close()
        STATE.update(running=False)


def keeper(server_cls, base_handler, log):
    """Tailscale peut demarrer apres le Labo (ouverture de session) : on reessaie tant que l'acces est demande."""
    while True:
        time.sleep(30)
        try:
            if config.load_settings().get("remote_enabled") and not STATE["running"]:
                start(server_cls, base_handler, lambda m: None)
                if STATE["running"]:
                    log(f"Accès téléphone ouvert : {url()}")
        except Exception:
            pass
