"""Serveur llama.cpp de test (port dedie, jamais celui du hub), llama-bench, et client OpenAI-compatible."""
import ctypes
import json
import re
import socket
import subprocess
import threading
import time
import urllib.error
import urllib.request
from ctypes import wintypes
from pathlib import Path

from . import config, capabilities

NO_WINDOW = 0x08000000


# -- Objet de travail Windows : si le Labo se ferme, llama-server se ferme avec lui (pas de GPU bloque) ----------
class _BASIC(ctypes.Structure):
    _fields_ = [("PerProcessUserTimeLimit", ctypes.c_int64), ("PerJobUserTimeLimit", ctypes.c_int64),
                ("LimitFlags", wintypes.DWORD), ("MinimumWorkingSetSize", ctypes.c_size_t),
                ("MaximumWorkingSetSize", ctypes.c_size_t), ("ActiveProcessLimit", wintypes.DWORD),
                ("Affinity", ctypes.c_size_t), ("PriorityClass", wintypes.DWORD), ("SchedulingClass", wintypes.DWORD)]


class _IO(ctypes.Structure):
    _fields_ = [(n, ctypes.c_uint64) for n in ("a", "b", "c", "d", "e", "f")]


class _EXT(ctypes.Structure):
    _fields_ = [("Basic", _BASIC), ("Io", _IO), ("ProcessMemoryLimit", ctypes.c_size_t),
                ("JobMemoryLimit", ctypes.c_size_t), ("PeakProcessMemoryUsed", ctypes.c_size_t),
                ("PeakJobMemoryUsed", ctypes.c_size_t)]


_job = None


def _attach(proc):
    global _job
    try:
        k32 = ctypes.WinDLL("kernel32", use_last_error=True)
        k32.CreateJobObjectW.restype = wintypes.HANDLE
        k32.AssignProcessToJobObject.argtypes = [wintypes.HANDLE, wintypes.HANDLE]
        k32.SetInformationJobObject.argtypes = [wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD]
        if _job is None:
            _job = k32.CreateJobObjectW(None, None)
            info = _EXT()
            info.Basic.LimitFlags = 0x2000  # JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
            k32.SetInformationJobObject(_job, 9, ctypes.byref(info), ctypes.sizeof(info))
        k32.AssignProcessToJobObject(_job, int(proc._handle))
    except Exception:
        pass


def port_free(port):
    with socket.socket() as s:
        s.settimeout(0.3)
        return s.connect_ex(("127.0.0.1", port)) != 0


class Engine:
    """Un seul modele charge a la fois sur le port de test."""

    def __init__(self, log):
        self.log = log
        self.proc = None
        self.model = None
        self.args = None
        self.load_time = None
        self.info = {}
        self.lock = threading.RLock()
        self.log_path = None

    @property
    def port(self):
        return int(config.load_settings().get("test_port", 8091))

    @property
    def base(self):
        return f"http://127.0.0.1:{self.port}"

    def running(self):
        return self.proc is not None and self.proc.poll() is None

    def status(self):
        return {"running": self.running(), "model": (self.model or {}).get("name") if self.running() else None,
                "key": (self.model or {}).get("key") if self.running() else None, "port": self.port,
                "vision": bool(self.running() and self.info.get("vision") and self.model
                               and capabilities.enabled(self.model["key"], "vision")),
                "load_time": self.load_time, "info": self.info if self.running() else {},
                "args": self.args if self.running() else None}

    def build_args(self, model, o):
        s = config.load_settings()
        ctx = int(o.get("ctx") or s["default_ctx"])
        a = [str(config.llama_exe("llama-server")), "-m", model["path"], "--host", "127.0.0.1", "--port", str(self.port),
             "--ctx-size", str(ctx), "--parallel", "1", "--jinja", "--flash-attn", o.get("flash", "on"),
             "--threads", str(o.get("threads") or s["threads"]), "--metrics", "--no-webui", "--alias", "labo-test"]
        kv = o.get("kv_type") or "f16"
        if kv != "f16":
            a += ["--cache-type-k", kv, "--cache-type-v", kv]
        if o.get("ngl") not in (None, "", "auto"):
            a += ["--fit", "off", "-ngl", str(o["ngl"])]
            if o.get("n_cpu_moe") not in (None, "", 0, "0"):
                a += ["--n-cpu-moe", str(o["n_cpu_moe"])]
        else:
            a += ["--fit", "on", "--fit-ctx", str(ctx)]
        if o.get("ubatch"):
            a += ["--ubatch-size", str(o["ubatch"])]
        rb = o.get("reasoning")
        if rb == "off":
            a += ["--reasoning-budget", "0"]
        elif isinstance(rb, (int, str)) and str(rb).isdigit():
            a += ["--reasoning-budget", str(rb)]
        if o.get("mmproj") and model.get("mmproj"):
            a += ["--mmproj", model["mmproj"], "--no-mmproj-offload"]
        extra = (o.get("extra_args") or "").strip()
        if extra:
            a += re.findall(r'"[^"]*"|\S+', extra)
            a = [x.strip('"') for x in a]
        return a

    def start(self, model, options, cancel=None, timeout=900):
        with self.lock:
            self.stop()
            if not port_free(self.port):
                raise RuntimeError(f"le port de test {self.port} est déjà occupé par un autre programme")
            args = self.build_args(model, options)
            self.log_path = config.LOG_DIR / f"llama-server-{int(time.time())}.log"
            self._purge_logs()
            self.log("Chargement de " + model["name"] + " …")
            t0 = time.time()
            logf = open(self.log_path, "w", encoding="utf-8", errors="replace")
            self.proc = subprocess.Popen(args, stdout=logf, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL,
                                         creationflags=NO_WINDOW, cwd=str(config.LLAMA_DIR))
            _attach(self.proc)
            self.model, self.args, self.info = model, args, {}
            while True:
                if self.proc.poll() is not None:
                    tail = self.log_tail(25)
                    self.proc = None
                    raise RuntimeError("llama-server s'est arrêté au chargement :\n" + tail)
                if cancel and cancel():
                    self.stop()
                    raise RuntimeError("annulé")
                if time.time() - t0 > timeout:
                    self.stop()
                    raise RuntimeError("chargement trop long (plus de %d s)" % timeout)
                try:
                    with urllib.request.urlopen(self.base + "/health", timeout=2) as r:
                        if r.status == 200:
                            break
                except Exception:
                    pass
                time.sleep(0.5)
            self.load_time = time.time() - t0
            self.info = self._parse_log()
            try:
                with urllib.request.urlopen(self.base + "/props", timeout=5) as r:
                    p = json.loads(r.read())
                self.info["vision"] = bool((p.get("modalities") or {}).get("vision"))
                self.info["n_ctx"] = (p.get("default_generation_settings") or {}).get("n_ctx")
            except Exception:
                pass
            self.log(f"Modèle chargé en {self.load_time:.1f} s ({self.info.get('offload', '?')})")
            return self.load_time

    def _parse_log(self):
        txt = self.log_tail(400)
        info = {}
        m = re.search(r"offloaded (\d+)/(\d+) layers to GPU", txt)
        if m:
            info["offload"] = f"{m.group(1)}/{m.group(2)} couches sur le GPU"
            info["layers_gpu"], info["layers"] = int(m.group(1)), int(m.group(2))
        m = re.search(r"CUDA0 model buffer size\s*=\s*([\d.]+) MiB", txt)
        if m:
            info["gpu_weights_mib"] = float(m.group(1))
        m = re.search(r"CPU(?:_Mapped)? model buffer size\s*=\s*([\d.]+) MiB", txt)
        if m:
            info["cpu_weights_mib"] = float(m.group(1))
        m = re.search(r"KV self size\s*=\s*([\d.]+) MiB|KV buffer size\s*=\s*([\d.]+) MiB", txt)
        if m:
            info["kv_mib"] = float(m.group(1) or m.group(2))
        if "n_cpu_moe" in txt or "--n-cpu-moe" in txt:
            pass
        return info

    def log_tail(self, n=50):
        try:
            lines = Path(self.log_path).read_text(encoding="utf-8", errors="replace").splitlines()
            return "\n".join(lines[-n:])
        except Exception:
            return ""

    def _purge_logs(self):
        logs = sorted(config.LOG_DIR.glob("llama-*.log"), key=lambda p: p.stat().st_mtime)
        for p in logs[:-30]:
            try:
                p.unlink()
            except Exception:
                pass

    def stop(self):
        with self.lock:
            if self.proc is not None:
                try:
                    self.proc.terminate()
                    self.proc.wait(20)
                except Exception:
                    try:
                        self.proc.kill()
                    except Exception:
                        pass
                self.log("Modèle déchargé, GPU libéré.")
            self.proc = None
            self.model = None


def llama_bench(model, options, cancel=None, timeout=1800):
    """Banc officiel llama.cpp : vitesse de lecture (pp) et d'ecriture (tg), sortie JSON."""
    s = config.load_settings()
    a = [str(config.llama_exe("llama-bench")), "-m", model["path"], "-o", "json", "-r", str(options.get("bench_reps", 3)),
         "-p", str(options.get("bench_pp", 512)), "-n", str(options.get("bench_tg", 128)), "-fa", "1",
         "-t", str(options.get("threads") or s["threads"])]
    depth = options.get("bench_depth")
    if depth:
        a += ["-d", f"0,{int(depth)}"]
    if options.get("ngl") not in (None, "", "auto"):
        a += ["-ngl", str(options["ngl"])]
        if options.get("n_cpu_moe") not in (None, "", 0, "0"):
            a += ["-ncmoe", str(options["n_cpu_moe"])]
    else:
        a += ["-fitt", "1024"]
    kv = options.get("kv_type") or "f16"
    if kv != "f16":
        a += ["-ctk", kv, "-ctv", kv]
    p = subprocess.Popen(a, stdout=subprocess.PIPE, stderr=subprocess.PIPE, stdin=subprocess.DEVNULL,
                         creationflags=NO_WINDOW, cwd=str(config.LLAMA_DIR), text=True, encoding="utf-8",
                         errors="replace")
    _attach(p)
    out_box = {}

    def reader():
        out_box["out"], out_box["err"] = p.communicate()

    th = threading.Thread(target=reader, daemon=True)
    th.start()
    t0 = time.time()
    while th.is_alive():
        if cancel and cancel():
            p.kill()
            raise RuntimeError("annulé")
        if time.time() - t0 > timeout:
            p.kill()
            raise RuntimeError("llama-bench trop long")
        time.sleep(0.5)
    out = out_box.get("out", "")
    try:
        data = json.loads(out[out.index("["):])
    except Exception:
        raise RuntimeError("llama-bench a échoué : " + (out_box.get("err", "") or out)[-1500:])
    rows = []
    for r in data:
        kind = "pp" if r.get("n_prompt") and not r.get("n_gen") else "tg"
        rows.append({"kind": kind, "n": r.get("n_prompt") or r.get("n_gen"), "depth": r.get("n_depth", 0),
                     "tps": r.get("avg_ts"), "stddev": r.get("stddev_ts"), "ngl": r.get("n_gpu_layers")})
    return rows


# -- Client OpenAI-compatible (serveur de test, serveur du hub ou toute API distante) --------------------------------
def chat(base_url, payload, api_key="", timeout=600, cancel=None):
    """Requete en flux : renvoie texte, raisonnement, appels d'outils, delai du premier jeton et vitesses."""
    url = base_url.rstrip("/") + "/chat/completions"
    body = dict(payload)
    body["stream"] = True
    body.setdefault("stream_options", {"include_usage": True})
    req = urllib.request.Request(url, data=json.dumps(body).encode("utf-8"),
                                 headers={"Content-Type": "application/json", "Accept": "text/event-stream"})
    if api_key:
        req.add_header("Authorization", f"Bearer {api_key}")
    t0 = time.time()
    ttft = None
    text, reasoning = [], []
    tools = {}
    usage, timings, finish = {}, {}, None
    try:
        r = urllib.request.urlopen(req, timeout=timeout)
    except urllib.error.HTTPError as e:
        msg = e.read().decode("utf-8", "replace")[:800]
        raise RuntimeError(f"HTTP {e.code} : {msg}")
    with r:
        for raw in r:
            if cancel and cancel():
                raise RuntimeError("annulé")
            line = raw.decode("utf-8", "replace").strip()
            if not line.startswith("data:"):
                continue
            data = line[5:].strip()
            if data == "[DONE]":
                break
            try:
                ev = json.loads(data)
            except Exception:
                continue
            if ev.get("error"):
                raise RuntimeError(str(ev["error"])[:800])
            if ev.get("usage"):
                usage = ev["usage"]
            if ev.get("timings"):
                timings = ev["timings"]
            for ch in ev.get("choices") or []:
                d = ch.get("delta") or {}
                if ch.get("finish_reason"):
                    finish = ch["finish_reason"]
                c = d.get("content")
                rc = d.get("reasoning_content") or d.get("reasoning")
                if (c or rc or d.get("tool_calls")) and ttft is None:
                    ttft = time.time() - t0
                if c:
                    text.append(c)
                if rc:
                    reasoning.append(rc)
                for tc in d.get("tool_calls") or []:
                    i = tc.get("index", 0)
                    slot = tools.setdefault(i, {"name": "", "arguments": ""})
                    fn = tc.get("function") or {}
                    if fn.get("name"):
                        slot["name"] += fn["name"]
                    if fn.get("arguments"):
                        slot["arguments"] += fn["arguments"]
    dur = time.time() - t0
    out = "".join(text)
    rsn = "".join(reasoning)
    # raisonnement laisse dans le texte (<think>…</think>) : on le separe
    m = re.match(r"\s*<think>(.*?)(</think>|$)", out, re.S)
    if m:
        rsn = (rsn + m.group(1)).strip()
        out = out[m.end():]
    ct = usage.get("completion_tokens") or timings.get("predicted_n")
    pt = usage.get("prompt_tokens") or timings.get("prompt_n")
    tg = timings.get("predicted_per_second")
    pp = timings.get("prompt_per_second")
    if not tg and ct and ttft is not None and dur - ttft > 0.05:
        tg = ct / (dur - ttft)
    calls = []
    for i in sorted(tools):
        t = tools[i]
        try:
            args = json.loads(t["arguments"]) if t["arguments"].strip() else {}
        except Exception:
            args = {"_brut": t["arguments"]}
        calls.append({"name": t["name"], "arguments": args})
    return {"text": out.strip(), "reasoning": rsn.strip(), "tool_calls": calls, "ttft": ttft, "duration": dur,
            "prompt_tokens": pt, "completion_tokens": ct, "pp_tps": pp, "tg_tps": tg, "finish": finish}


def list_remote_models(base_url, api_key=""):
    req = urllib.request.Request(base_url.rstrip("/") + "/models")
    if api_key:
        req.add_header("Authorization", f"Bearer {api_key}")
    with urllib.request.urlopen(req, timeout=8) as r:
        data = json.loads(r.read())
    return [m.get("id") for m in data.get("data", [])]
