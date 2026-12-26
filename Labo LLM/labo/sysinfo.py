"""Mesures materielles (GPU via nvidia-smi, RAM et CPU via l'API Windows) et estimations d'adequation."""
import ctypes
import json
import os
import shutil
import subprocess
import threading
import time
import urllib.request
from collections import deque
from ctypes import wintypes
from functools import lru_cache

from . import config, capabilities

NO_WINDOW = 0x08000000


class _MEMSTAT(ctypes.Structure):
    _fields_ = [("dwLength", wintypes.DWORD), ("dwMemoryLoad", wintypes.DWORD),
                ("ullTotalPhys", ctypes.c_uint64), ("ullAvailPhys", ctypes.c_uint64),
                ("ullTotalPageFile", ctypes.c_uint64), ("ullAvailPageFile", ctypes.c_uint64),
                ("ullTotalVirtual", ctypes.c_uint64), ("ullAvailVirtual", ctypes.c_uint64),
                ("ullAvailExtendedVirtual", ctypes.c_uint64)]


def ram():
    m = _MEMSTAT()
    m.dwLength = ctypes.sizeof(m)
    ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(m))
    return {"total": m.ullTotalPhys / 2**30, "free": m.ullAvailPhys / 2**30,
            "used": (m.ullTotalPhys - m.ullAvailPhys) / 2**30}


_last_cpu = None


def commit_memory():
    """Engagement mémoire Windows, distinct du volume réellement paginé sur disque."""
    m = _MEMSTAT()
    m.dwLength = ctypes.sizeof(m)
    if not ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(m)):
        return {}
    return {"total_gib": m.ullTotalPageFile / 2**30, "free_gib": m.ullAvailPageFile / 2**30,
            "used_gib": (m.ullTotalPageFile - m.ullAvailPageFile) / 2**30}


def cpu_percent():
    global _last_cpu
    idle, kern, user = wintypes.FILETIME(), wintypes.FILETIME(), wintypes.FILETIME()
    ctypes.windll.kernel32.GetSystemTimes(ctypes.byref(idle), ctypes.byref(kern), ctypes.byref(user))
    v = lambda ft: (ft.dwHighDateTime << 32) | ft.dwLowDateTime
    cur = (v(idle), v(kern), v(user))
    prev, _last_cpu = _last_cpu, cur
    if not prev:
        return 0.0
    di, dk, du = (cur[i] - prev[i] for i in range(3))
    total = dk + du
    return max(0.0, min(100.0, 100.0 * (total - di) / total)) if total else 0.0


_gpu_static = {}


def _gpu_hub():
    """Carte non NVIDIA (ou nvidia-smi absent) : nom et memoire releves par le hub (machine.json), sans mesure en direct."""
    m = config.machine_hub()
    g = m.get("gpu") or {}
    if m.get("backend") == "cpu" or not g.get("vram"):
        return {}
    return {"name": g.get("nom"), "vram_total": float(g["vram"]), "vram_used": None, "util": None, "temp": None,
            "power": None, "clock": None, "driver": g.get("pilote")}


class _NVMEM(ctypes.Structure):
    _fields_ = [("version", ctypes.c_uint), ("total", ctypes.c_ulonglong), ("reserved", ctypes.c_ulonglong),
                ("free", ctypes.c_ulonglong), ("used", ctypes.c_ulonglong)]


class _Nvml:
    """Bibliotheque du pilote NVIDIA, celle que nvidia-smi interroge : memes valeurs sans lancer un processus par seconde."""

    def __init__(self):
        self.lib = self.carte = None
        self.reprise = 0.0
        self.lock = threading.Lock()

    def _ouvrir(self):
        lib = ctypes.WinDLL(os.path.join(os.environ.get("SystemRoot", r"C:\Windows"), "System32", "nvml.dll"))
        if lib.nvmlInit_v2():
            raise OSError("NVML indisponible")
        carte = ctypes.c_void_p()
        if lib.nvmlDeviceGetHandleByIndex_v2(0, ctypes.byref(carte)):
            lib.nvmlShutdown()
            raise OSError("aucune carte NVIDIA")
        self.lib, self.carte = lib, carte

    def _nombre(self, fonction, *args):
        v = ctypes.c_uint()
        return None if fonction(self.carte, *args, ctypes.byref(v)) else float(v.value)

    def lire(self):
        """Releve de la premiere carte, ou None : nvidia-smi prend alors le relais."""
        with self.lock:
            try:
                if self.lib is None:
                    if time.time() < self.reprise:
                        return None
                    self._ouvrir()
                n = self.lib
                m = _NVMEM(version=ctypes.sizeof(_NVMEM) | 2 << 24)
                nom, pilote = ctypes.create_string_buffer(96), ctypes.create_string_buffer(96)
                if (n.nvmlDeviceGetMemoryInfo_v2(self.carte, ctypes.byref(m)) or n.nvmlDeviceGetName(self.carte, nom, 96)
                        or n.nvmlSystemGetDriverVersion(pilote, 96)):
                    raise OSError("relevé NVML impossible")
                taux = (ctypes.c_uint * 2)()
                util = None if n.nvmlDeviceGetUtilizationRates(self.carte, ctypes.byref(taux)) else float(taux[0])
                watts = self._nombre(n.nvmlDeviceGetPowerUsage)
                return {"name": nom.value.decode("utf-8", "replace"), "vram_total": m.total / 2**30, "vram_used": m.used / 2**30,
                        "util": util, "temp": self._nombre(n.nvmlDeviceGetTemperature, 0),
                        "power": None if watts is None else watts / 1000, "clock": self._nombre(n.nvmlDeviceGetClockInfo, 1),
                        "driver": pilote.value.decode("utf-8", "replace")}
            except (OSError, AttributeError):
                # pilote absent, trop ancien ou mis a jour pendant que le Labo tourne : nouvel essai plus tard
                if self.lib is not None:
                    self.lib.nvmlShutdown()
                self.lib = self.carte = None
                self.reprise = time.time() + 60
                return None


_nvml = _Nvml()


def gpu():
    """Un releve de la carte NVIDIA ; sans elle, ce que le hub a releve (machine.json) ; {} sans carte utilisable."""
    g = _nvml.lire()
    if g:
        _gpu_static.update(name=g["name"], vram_total=g["vram_total"], driver=g["driver"])
        return g
    try:
        out = subprocess.run(
            ["nvidia-smi", "--query-gpu=name,memory.total,memory.used,utilization.gpu,temperature.gpu,power.draw,"
             "clocks.sm,driver_version", "--format=csv,noheader,nounits"],
            capture_output=True, text=True, timeout=5, creationflags=NO_WINDOW).stdout.strip().splitlines()
        if not out:
            return _gpu_hub()
        f = [s.strip() for s in out[0].split(",")]
        num = lambda s: float(s) if s.replace(".", "", 1).isdigit() else None
        g = {"name": f[0], "vram_total": num(f[1]) / 1024, "vram_used": num(f[2]) / 1024, "util": num(f[3]),
             "temp": num(f[4]), "power": num(f[5]), "clock": num(f[6]), "driver": f[7]}
        _gpu_static.update(name=g["name"], vram_total=g["vram_total"], driver=g["driver"])
        return g
    except Exception:
        return _gpu_hub()


def disk(path=None):
    p = path or config.MODELS_DIR
    try:
        u = shutil.disk_usage(p)
        return {"total": u.total / 2**30, "free": u.free / 2**30}
    except Exception:
        return {}


def cpu_name():
    try:
        import winreg
        k = winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, r"HARDWARE\DESCRIPTION\System\CentralProcessor\0")
        return winreg.QueryValueEx(k, "ProcessorNameString")[0].strip()
    except Exception:
        return "CPU"


def http_json(url, timeout=2.0):
    try:
        with urllib.request.urlopen(url, timeout=timeout) as r:
            return json.loads(r.read().decode("utf-8", "replace"))
    except Exception:
        return None


def hub_server():
    """Etat du serveur Qwen du hub (port 8080) : il occupe la carte graphique quand il tourne."""
    base = f"http://127.0.0.1:{config.HUB_SERVER_PORT}"
    if not config.port_ouvert(config.HUB_SERVER_PORT):
        return {"running": False}
    h = http_json(base + "/health", 1.0)
    if h is None:
        return {"running": False}
    m = http_json(base + "/v1/models", 1.5) or {}
    ids = [d.get("id") for d in m.get("data", [])]
    props = http_json(base + "/props", 1.5) or {}
    path = props.get("model_path") or ""
    vision = bool((props.get("modalities") or {}).get("vision") and path and capabilities.enabled(path, "vision"))
    return {"running": True, "vision": vision, "url": base + "/v1", "models": ids, "model_path": path,
            "n_ctx": (props.get("default_generation_settings") or {}).get("n_ctx")}


def hub_busy():
    """Le serveur Qwen du hub est-il en train de repondre (une requete en cours) ?"""
    if not config.port_ouvert(config.HUB_SERVER_PORT):
        return False
    s = http_json(f"http://127.0.0.1:{config.HUB_SERVER_PORT}/slots", 1.5)
    return bool(isinstance(s, list) and any(x.get("is_processing") for x in s))


def llama_version():
    exe = config.llama_exe("llama-server")
    try:
        st = exe.stat()
    except OSError:
        return None
    try:
        return _version(str(exe), st.st_size, st.st_mtime_ns)
    except Exception:
        return "?"


@lru_cache(maxsize=4)
def _version(exe, taille, date):
    """Relue seulement quand llama.cpp est remplace ; un echec (exception) n'est pas garde en memoire."""
    out = subprocess.run([exe, "--version"], capture_output=True, text=True, timeout=20, creationflags=NO_WINDOW)
    return next(l.split(":", 1)[1].strip() for l in (out.stdout + out.stderr).splitlines() if l.startswith("version:"))


class Monitor:
    """Releve toutes les secondes ; garde 15 minutes en memoire ; ecrit dans la base pendant un test."""

    def __init__(self):
        self.history = deque(maxlen=900)
        self.run_id = None
        self._stop = False
        self._lock = threading.Lock()
        threading.Thread(target=self._loop, daemon=True, name="monitor").start()

    def _loop(self):
        from . import db
        n = 0
        while not self._stop:
            t0 = time.time()
            g, r = gpu(), ram()
            s = {"t": t0, "vram_used": g.get("vram_used"), "vram_total": g.get("vram_total"),
                 "gpu_util": g.get("util"), "gpu_temp": g.get("temp"), "gpu_power": g.get("power"),
                 "ram_used": r["used"], "ram_total": r["total"], "cpu": cpu_percent()}
            with self._lock:
                self.history.append(s)
            n += 1
            rid = self.run_id
            if rid is not None and n % 2 == 0:
                try:
                    db.add_metric(rid, s)
                except Exception:
                    pass
            time.sleep(max(0.2, 1.0 - (time.time() - t0)))

    def since(self, t):
        with self._lock:
            return [s for s in self.history if s["t"] > t]

    def last(self):
        with self._lock:
            return self.history[-1] if self.history else {}

    def peak_vram(self, since_t):
        with self._lock:
            v = [s["vram_used"] for s in self.history if s["t"] >= since_t and s["vram_used"] is not None]
        return max(v) if v else None


def machine():
    g = gpu()
    r = ram()
    s = config.load_settings()
    return {"gpu": g.get("name") or _gpu_static.get("name"), "vram_total": g.get("vram_total") or 0,
            "ram_total": r["total"], "cpu": cpu_name(), "gpu_bw": s["gpu_bandwidth_gbs"], "ram_bw": s["ram_bandwidth_gbs"]}


def fit(size_bytes, params_b=None, active_b=None, mach=None, ctx=8192):
    """Estime ou tourne un modele de cette taille et sa vitesse d'ecriture (borne par la bande passante memoire)."""
    m = mach or machine()
    gb = size_bytes / 2**30
    vram = m["vram_total"] or 0
    kv = 0.25 + ctx / 32768 * 0.6           # cache KV + tampons de calcul, ordre de grandeur
    usable_gpu = max(0.0, vram - 0.9)        # Windows et l'affichage gardent ~0.9 Go
    ratio_active = (active_b / params_b) if (active_b and params_b and active_b < params_b) else 1.0
    if gb + kv <= usable_gpu:
        level, label = "gpu", "Tout sur le GPU"
        tg = m["gpu_bw"] * 0.7 / max(0.1, gb * ratio_active)
    elif gb + kv <= usable_gpu + m["ram_total"] * 0.75:
        level = "mixte"
        on_gpu = max(0.0, usable_gpu - kv)
        frac_gpu = on_gpu / gb
        if ratio_active < 1:
            label = "GPU + RAM (MoE : bon compromis)"
        else:
            label = "GPU + RAM (plus lent)"
        bytes_tok = gb * ratio_active
        t = bytes_tok * frac_gpu / (m["gpu_bw"] * 0.7) + bytes_tok * (1 - frac_gpu) / (m["ram_bw"] * 0.8)
        tg = 1 / t if t > 0 else None
    else:
        level, label, tg = "trop", "Trop gros pour cette machine", None
    return {"level": level, "label": label, "est_tg": round(tg, 1) if tg else None, "gb": round(gb, 2)}
