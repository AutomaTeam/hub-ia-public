"""Telecommande du HUB IA depuis le telephone (via Tailscale) : voir l'etat du hub et lancer quelques actions.

Lancement : python -m telecommande.serveur [--port 8770]
Routes :
  GET  /api/etat               -> {"serveur": ..., "modele": ..., "heure": ...}
  POST /api/action  {"action": "<nom>"}  -> lance l'action (voir ACTIONS)
"""
import argparse
import json
import os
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
    with open(CONFIG_FILE, "w", encoding="utf-8") as f:
        json.dump(cfg, f, indent=1)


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

    def do_GET(self):
        if self.path == "/api/etat":
            return self._json(etat_hub())
        return self._json({"erreur": "introuvable"}, 404)

    def do_POST(self):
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
    a = ap.parse_args(argv)
    srv = creer_serveur(a.port)
    print("Telecommande sur le port %d" % a.port)
    srv.serve_forever()


if __name__ == "__main__":
    main()
