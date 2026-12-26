"""Labo LLM — point d'entree. Lance le serveur local (port 8765) puis ouvre la fenetre de l'application.

    pythonw labo.py                 serveur + fenetre (Edge en mode application)
    pythonw labo.py --page run/3    idem, sur une page precise (reutilise la fenetre deja ouverte)
    python  labo.py --serveur       serveur seul (le Hub IA l'utilise pour afficher l'onglet Labo LLM)
"""
import ctypes
import json
import os
import subprocess
import sys
import threading
import time
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from labo import config  # noqa: E402

URL = f"http://{config.APP_HOST}:{config.APP_PORT}/"

if sys.stdout is None or "pythonw" in sys.executable.lower():
    f = open(config.LOG_DIR / "labo-console.log", "a", encoding="utf-8", buffering=1)
    sys.stdout = sys.stderr = f


def already_running():
    if not config.port_ouvert(config.APP_PORT):
        return False
    try:
        with urllib.request.urlopen(URL + "api/ping", timeout=1.5) as r:
            return json.loads(r.read()).get("app") == "labo-llm"
    except Exception:
        return False


def api(path, data=None):
    req = urllib.request.Request(URL + "api/" + path, data=None if data is None else json.dumps(data).encode(),
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=3) as r:
        return json.loads(r.read())


def focus_window():
    """Ramene la fenetre du Labo (Edge en mode application, titre "Labo LLM ...") au premier plan."""
    if os.name != "nt":
        return False
    u = ctypes.windll.user32
    found = []

    @ctypes.WINFUNCTYPE(ctypes.c_bool, ctypes.c_void_p, ctypes.c_void_p)
    def cb(h, _):
        n = u.GetWindowTextLengthW(h)
        if n and u.IsWindowVisible(h):
            b = ctypes.create_unicode_buffer(n + 1)
            u.GetWindowTextW(h, b, n + 1)
            if b.value.startswith("Labo LLM"):
                found.append(h)
        return True

    u.EnumWindows(cb, 0)
    for h in found:
        if u.IsIconic(h):
            u.ShowWindow(h, 9)          # SW_RESTORE
        u.SetForegroundWindow(h)
        return True
    return False


def open_window(page=""):
    edge = None
    for base in (os.environ.get("ProgramFiles(x86)"), os.environ.get("ProgramFiles"), os.environ.get("LOCALAPPDATA")):
        if base:
            p = Path(base) / "Microsoft" / "Edge" / "Application" / "msedge.exe"
            if p.exists():
                edge = p
                break
    if edge:
        profile = config.DATA_DIR / "fenetre"
        subprocess.Popen([str(edge), f"--app={URL}{'#/' + page if page else ''}", f"--user-data-dir={profile}", "--window-size=1560,980",
                          "--no-first-run", "--no-default-browser-check", "--disable-features=Translate"])
    else:
        import webbrowser
        webbrowser.open(URL + ("#/" + page if page else ""))


def show(page):
    """Fenetre deja ouverte : y afficher la page demandee et la ramener devant ; sinon en ouvrir une."""
    try:
        if api("ui/goto", {"page": page}).get("window") if page else api("hub/status").get("window"):
            time.sleep(0.15)
            if focus_window():
                return
    except Exception:
        pass
    open_window(page)


def main():
    server_only = "--serveur" in sys.argv
    page = sys.argv[sys.argv.index("--page") + 1] if "--page" in sys.argv[:-1] else ""
    if already_running():
        if not server_only:
            show(page)
        return
    from labo import api
    t = threading.Thread(target=api.serve, daemon=True)
    t.start()
    for _ in range(50):
        if already_running():
            break
        time.sleep(0.1)
    if not server_only:
        open_window(page)
    t.join()


if __name__ == "__main__":
    main()
