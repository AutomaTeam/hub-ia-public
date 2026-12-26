"""Telecommande du HUB IA depuis le telephone (via Tailscale) : voir l'etat du hub et lancer quelques actions.

Lancement : python -m telecommande.serveur [--port 8770]
Routes :
  GET  /api/etat               -> {"serveur": ..., "modele": ..., "heure": ...}
  POST /api/action  {"action": "<nom>"}  -> lance l'action (voir ACTIONS)
"""
import argparse
import getpass
import hashlib
import hmac
import json
import os
import secrets
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ICI = os.path.dirname(os.path.abspath(__file__))
CONFIG_FILE = os.path.join(ICI, "..", "telecommande.json")


def maintenant():
    """Heure courante (secondes). Toujours passer par cette fonction : les tests la remplacent."""
    return time.time()


def etat_hub():
    return {"serveur": "inconnu", "modele": os.environ.get("HUB_MODELE", ""), "heure": int(maintenant())}


ACTIONS = {
    "arreter_serveur": lambda: None,
    "redemarrer_serveur": lambda: None,
}


def lire_config():
    try:
        with open(CONFIG_FILE, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def ecrire_config(cfg):
    tmp = CONFIG_FILE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(cfg, f, indent=1)
    os.replace(tmp, CONFIG_FILE)


ITERATIONS = 200_000
DUREE_JETON = 3600
ESSAIS_MAX = 5
BLOCAGE = 60
BLOCAGE_MAX = 3600
_verrou = threading.Lock()
_jetons = {}                    # jeton -> expiration
_echecs = {"n": 0, "jusqu_a": 0.0, "series": 0}


def _hacher(mdp, sel, iterations):
    return hashlib.pbkdf2_hmac("sha256", mdp.encode("utf-8"), sel, iterations).hex()


def definir_mot_de_passe(mdp):
    if not isinstance(mdp, str) or len(mdp) < 8:
        raise ValueError("mot de passe trop court (8 caracteres minimum)")
    sel = secrets.token_bytes(16)
    cfg = lire_config()
    cfg.update({"sel": sel.hex(), "iterations": ITERATIONS, "hash": _hacher(mdp, sel, ITERATIONS)})
    with _verrou:
        ecrire_config(cfg)
        _jetons.clear()


def _mot_de_passe_ok(mdp):
    cfg = lire_config()
    try:
        sel, it, attendu = bytes.fromhex(cfg["sel"]), int(cfg["iterations"]), cfg["hash"]
    except (KeyError, ValueError, TypeError):
        return False
    if not isinstance(mdp, str):
        return False
    return hmac.compare_digest(_hacher(mdp, sel, it), attendu)


def connexion(mdp):
    """Renvoie (code, reponse)."""
    with _verrou:
        t = maintenant()
        if t < _echecs["jusqu_a"]:
            return 429, {"erreur": "trop d'essais, reessayez plus tard", "reessayer_dans": int(_echecs["jusqu_a"] - t) + 1}
        if not _mot_de_passe_ok(mdp):
            _echecs["n"] += 1
            if _echecs["n"] >= ESSAIS_MAX:
                _echecs["n"] = 0
                _echecs["series"] += 1
                _echecs["jusqu_a"] = t + min(BLOCAGE_MAX, BLOCAGE * 2 ** (_echecs["series"] - 1))
            return 401, {"erreur": "mot de passe incorrect"}
        _echecs.update(n=0, series=0, jusqu_a=0.0)
        jeton = secrets.token_hex(32)
        _jetons[jeton] = t + DUREE_JETON
        return 200, {"jeton": jeton, "expire_dans": DUREE_JETON}


def jeton_valide(jeton):
    with _verrou:
        fin = _jetons.get(jeton) if isinstance(jeton, str) else None
        if fin is None:
            return False
        if maintenant() >= fin:
            del _jetons[jeton]
            return False
        return True


def deconnexion(jeton):
    with _verrou:
        _jetons.pop(jeton, None)


class Handler(BaseHTTPRequestHandler):
    actions = ACTIONS

    def log_message(self, *a):
        pass

    def _json(self, obj, code=200):
        corps = json.dumps(obj).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(corps)))
        self.end_headers()
        self.wfile.write(corps)

    def _corps(self):
        n = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(n) or b"{}") if n else {}

    def _jeton(self):
        h = self.headers.get("Authorization", "")
        return h[7:].strip() if h.startswith("Bearer ") else None

    def _autorise(self):
        if jeton_valide(self._jeton()):
            return True
        self._json({"erreur": "connexion requise"}, 401)
        return False

    def do_GET(self):
        if self.path.startswith("/api/") and not self._autorise():
            return None
        if self.path == "/api/etat":
            return self._json(etat_hub())
        return self._json({"erreur": "introuvable"}, 404)

    def do_POST(self):
        if self.path == "/api/connexion":
            try:
                corps = self._corps()
            except ValueError:
                return self._json({"erreur": "JSON invalide"}, 400)
            code, rep = connexion(corps.get("mot_de_passe") if isinstance(corps, dict) else None)
            return self._json(rep, code)
        if self.path.startswith("/api/") and not self._autorise():
            return None
        if self.path == "/api/deconnexion":
            deconnexion(self._jeton())
            return self._json({"ok": True})
        if self.path == "/api/action":
            try:
                nom = self._corps().get("action")
            except ValueError:
                return self._json({"erreur": "JSON invalide"}, 400)
            fn = self.actions.get(nom)
            if not fn:
                return self._json({"erreur": "action inconnue"}, 400)
            fn()
            return self._json({"ok": True, "action": nom})
        return self._json({"erreur": "introuvable"}, 404)


def creer_serveur(port=8770, actions=None, hote="0.0.0.0"):
    classe = type("HandlerConfigure", (Handler,), {"actions": actions if actions is not None else ACTIONS})
    return ThreadingHTTPServer((hote, port), classe)


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8770)
    ap.add_argument("--definir-mot-de-passe", action="store_true")
    a = ap.parse_args(argv)
    if a.definir_mot_de_passe:
        definir_mot_de_passe(getpass.getpass("Nouveau mot de passe : "))
        print("Mot de passe enregistre.")
        return
    srv = creer_serveur(a.port)
    print("Telecommande sur le port %d" % a.port)
    srv.serve_forever()


if __name__ == "__main__":
    main()
