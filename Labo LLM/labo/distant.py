"""Acces au Labo depuis le telephone par Tailscale (reseau prive des appareils de l'utilisateur).

Un second serveur ecoute uniquement sur l'adresse Tailscale du PC (100.x.y.z), jamais sur le reseau local ni sur
Internet. Il demande un code d'acces (reglages du Labo), puis pose un cookie de session. Certaines actions restent
reservees au PC : reglages, suites personnalisees (elles peuvent executer du code), ouvrir un dossier, quitter.
"""
import hmac
import json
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

# POST / DELETE refuses depuis le telephone
BLOCKED = (("POST", "/api/settings"), ("POST", "/api/suites"), ("DELETE", "/api/suites/"), ("POST", "/api/open"),
           ("POST", "/api/quit"), ("POST", "/api/ui/goto"), ("POST", "/api/judge/test"), ("POST", "/api/endpoint/models"), ("POST", "/api/remote/"))

_lock = threading.Lock()
_ecoute = threading.RLock()     # ouverture et fermeture de l'acces : demarrage, reglages et surveillance se croisent
_sessions = {}          # jeton -> expiration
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


# -- sessions ------------------------------------------------------------------------------------------------------
def check_code(addr, code):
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
            _sessions[tok] = now + SESSION_DAYS * 86400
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
    with _lock:
        exp = _sessions.get(tok)
        if exp and exp > time.time():
            return True
        _sessions.pop(tok, None)
    return False


def forget_sessions():
    """Nouveau code ou acces coupe : les telephones deja connectes doivent saisir le code a nouveau."""
    with _lock:
        _sessions.clear()


LOGIN_PAGE = """<!doctype html><html lang="fr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><meta name="theme-color" content="#0d1019">
<meta name="apple-mobile-web-app-capable" content="yes"><meta name="apple-mobile-web-app-title" content="HUB IA"><meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<link rel="manifest" href="/hub.webmanifest"><link rel="apple-touch-icon" href="/icone.png"><title>HUB IA · Connexion</title>
<style>*{box-sizing:border-box}body{margin:0;min-height:100vh;min-height:100dvh;padding:max(16px,env(safe-area-inset-top)) max(16px,env(safe-area-inset-right)) max(16px,env(safe-area-inset-bottom)) max(16px,env(safe-area-inset-left));display:flex;align-items:center;justify-content:center;background:#0d1019;color:#e7e9f0;font:16px system-ui,-apple-system,sans-serif}
form{background:#1a1f2e;border:1px solid #2a3148;border-radius:16px;padding:28px 24px;width:min(340px,88vw)}h1{font-size:20px;margin:0 0 6px}
p{color:#8b93a7;font-size:14px;margin:0 0 18px}input{width:100%;box-sizing:border-box;font-size:24px;letter-spacing:6px;text-align:center;padding:12px;border-radius:10px;border:1px solid #353d58;background:#151925;color:#fff}
button{margin-top:14px;width:100%;padding:13px;border:0;border-radius:10px;background:#9baaff;color:#0d1019;font-size:16px;font-weight:600}#e{color:#ff6b81;font-size:14px;min-height:20px;margin-top:10px}</style></head>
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
                    tok = check_code(self.client_address[0], self.body().get("code", ""))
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
            if any(method == m and (path == p or (p.endswith("/") and path.startswith(p))) for m, p in BLOCKED):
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
