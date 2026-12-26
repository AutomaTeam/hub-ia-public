"""Chemins, ports et reglages persistants du Labo LLM."""
import json
import os
import socket
import threading
import time
from pathlib import Path

APP_DIR = Path(__file__).resolve().parent.parent          # ...\HUB IA\Labo LLM
HUB_DIR = APP_DIR.parent                                  # ...\HUB IA
DATA_DIR = HUB_DIR / "Données" / "LaboLLM"
UI_DIR = APP_DIR / "ui"
SUITES_DIR = APP_DIR / "suites"
USER_SUITES_DIR = DATA_DIR / "suites"
LOG_DIR = DATA_DIR / "journaux"

# Les modeles vivent la ou le hub et l'Atelier les cherchent deja (HUB IA\Donnees\GodotLocalAI). On lit et ecrit
# le dossier reel ; les installed.json gardent la forme de chemin du hub (jonction %LOCALAPPDATA%\Programs\GodotLocalAI).
GODOT_AI_DIR = HUB_DIR / "Données" / "GodotLocalAI"
JUNCTION_DIR = Path(os.environ.get("LOCALAPPDATA", "")) / "Programs" / "GodotLocalAI"
MODELS_DIR = GODOT_AI_DIR / "HuggingFace"


def hub_path(p):
    """Chemin reel -> forme utilisee par le hub dans ses fichiers (via la jonction), si la jonction existe."""
    p = Path(p)
    try:
        rel = p.relative_to(GODOT_AI_DIR)
    except ValueError:
        return str(p)
    return str(JUNCTION_DIR / rel) if JUNCTION_DIR.exists() else str(p)


LLAMA_DIR = GODOT_AI_DIR / "llama.cpp"
HUB_SCRIPT = HUB_DIR / "Qwen pour Claude" / "qwen-claude.ps1"

APP_HOST = "127.0.0.1"
APP_PORT = 8765
HUB_SERVER_PORT = 8080          # serveur Qwen du hub (Claude Code) : jamais touche sans demande explicite

for d in (DATA_DIR, USER_SUITES_DIR, LOG_DIR):
    d.mkdir(parents=True, exist_ok=True)

SETTINGS_FILE = DATA_DIR / "reglages.json"
MACHINE_FILE = HUB_DIR / "Données" / "machine.json"      # materiel releve par le hub (Qwen pour Claude\machine.ps1)


def machine_hub():
    """machine.json du hub ({} s'il manque) : carte graphique (toutes marques), RAM, coeurs physiques."""
    try:
        return json.loads(MACHINE_FILE.read_text(encoding="utf-8-sig"))
    except Exception:
        return {}


def _bandes_passantes():
    """Bandes passantes memoire (Go/s) par defaut : mesurees sur le PC d'origine, ordre de grandeur ailleurs."""
    m = machine_hub()
    g = (m.get("gpu") or {}) if m.get("backend") != "cpu" else {}
    nom = (g.get("nom") or "").upper()
    table = [("4090", 1008), ("4080", 717), ("3090", 936), ("3080", 760), ("4070 TI", 504), ("4070", 504),
             ("3070", 448), ("3060 TI", 448), ("4060 TI", 288), ("3060", 360), ("4060", 272), ("5090", 1792),
             ("5080", 960), ("5070", 672), ("7900", 960), ("7800", 624), ("7700", 432), ("6800", 512),
             ("7600", 288), ("6700", 384), ("6600", 224), ("A770", 560), ("A750", 512), ("B580", 456)]
    gpu = next((v for k, v in table if k in nom), None)
    if gpu is None:
        vram = float(g.get("vram") or 0)
        gpu = 450 if vram >= 16 else 300 if vram >= 8 else 200 if vram >= 3 else 0
    ram = 70 if "W-2255" in (m.get("processeur") or "") else 50
    return gpu or 300, ram


_BP_GPU, _BP_RAM = _bandes_passantes()
DEFAULTS = {
    "hf_token": "",
    "extra_model_dirs": [],
    "test_port": 8091,
    "threads": int(machine_hub().get("coeurs") or 0) or max(1, (os.cpu_count() or 2) // 2),   # coeurs physiques
    "default_ctx": 16384,
    "verify_sha": True,
    "run_code": True,
    "judge": {"url": "", "model": "", "api_key": ""},
    "gpu_bandwidth_gbs": _BP_GPU,   # 448 : RTX 3060 Ti (sinon d'apres le nom de la carte)
    "ram_bandwidth_gbs": _BP_RAM,   # 70 : Xeon W-2255, 4 canaux DDR4 (efficace) ; 50 ailleurs
    "auto_quit_minutes": 3,
    "remote_enabled": False,        # acces depuis le telephone par Tailscale (labo/distant.py)
    "remote_code": "",
    "remote_chat": False,
    "nuit_debut": 1,                # tests « de nuit » : de 1 h a 7 h (heure du PC)
    "nuit_fin": 7,           # conversations avec Qwen depuis le telephone (Claude Code agit sur le PC) : choisi sur le PC
}

_lock = threading.Lock()


def load_settings():
    data = dict(DEFAULTS)
    for essai in range(5):          # lu pendant un remplacement (ecrire_atomique) : on reessaie
        if not SETTINGS_FILE.exists():
            break
        try:
            data.update(json.loads(SETTINGS_FILE.read_text(encoding="utf-8")))
            break
        except Exception:
            time.sleep(0.02)
    return data


def save_settings(changes):
    with _lock:
        data = load_settings()
        for k, v in changes.items():
            if k in DEFAULTS:
                data[k] = v
        ecrire_atomique(SETTINGS_FILE, json.dumps(data, indent=2, ensure_ascii=False))
        return data


def ecrire_atomique(chemin, texte):
    """Fichier temporaire puis remplacement : un lecteur (le hub lit reglages.json) ne voit jamais un fichier a moitie
    ecrit. S'il a le fichier ouvert a cet instant, Windows refuse le remplacement : on reessaie, puis ecriture directe."""
    tmp = chemin.with_name(chemin.name + ".tmp")
    tmp.write_text(texte, encoding="utf-8")
    for _ in range(40):
        try:
            os.replace(tmp, chemin)
            return
        except PermissionError:
            time.sleep(0.05)
    chemin.write_text(texte, encoding="utf-8")
    tmp.unlink(missing_ok=True)


def port_ouvert(port, delai=0.25):
    """Windows insiste 2 s avant de dire qu'un port local est ferme, alors qu'un port ouvert repond en moins d'1 ms."""
    try:
        with socket.create_connection((APP_HOST, port), delai):
            return True
    except OSError:
        return False


def hf_token():
    return load_settings().get("hf_token") or os.environ.get("HF_TOKEN", "")


def llama_exe(name):
    return LLAMA_DIR / f"{name}.exe"


def model_dirs():
    dirs = [MODELS_DIR]
    for d in load_settings().get("extra_model_dirs") or []:
        p = Path(d)
        if p.exists() and p not in dirs:
            dirs.append(p)
    return dirs
