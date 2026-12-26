"""Ordonnancement local, cycle de vie et télémétrie du Labo."""
import json
import os
import subprocess
import threading
import time
from collections import OrderedDict, deque
from collections.abc import Callable
from concurrent.futures import Future, ThreadPoolExecutor
from contextlib import contextmanager
from dataclasses import dataclass, field
from heapq import heappop, heappush
from itertools import count

from . import sysinfo


class ResourceLimit(RuntimeError):
    """Le Labo doit libérer les ressources qu'il détient."""


def resources(path):
    ram = sysinfo.ram()
    gpu = sysinfo.gpu()
    return {
        "time": time.time(),
        "ram": ram,
        "cpu_percent": sysinfo.cpu_percent(),
        "gpu": gpu,
        "commit": sysinfo.commit_memory(),
        "disk": sysinfo.disk(path),
    }


class ResourceGuard:
    def __init__(self, path, min_ram=0.15, min_disk_gib=2, interval=2):
        self.path = path
        self.min_ram = min_ram
        self.min_disk = min_disk_gib
        self.interval = interval
        self.stop = threading.Event()
        self.samples = []
        self.failure = None
        self._pagefile = None
        self._next_pagefile = 0

    def _sample(self):
        sample = resources(self.path)
        if os.name == "nt" and time.monotonic() >= self._next_pagefile:
            self._next_pagefile = time.monotonic() + 15
            try:
                usage = subprocess.run(
                    ["powershell.exe", "-NoProfile", "-NonInteractive", "-Command",
                     "(Get-CimInstance Win32_PageFileUsage | Measure-Object CurrentUsage -Sum).Sum"],
                    capture_output=True, text=True, timeout=5, creationflags=sysinfo.NO_WINDOW,
                )
                self._pagefile = int(usage.stdout.strip()) if usage.returncode == 0 else None
            except (OSError, ValueError, subprocess.TimeoutExpired):
                self._pagefile = None
        sample["pagefile_used_mib"] = self._pagefile
        self.samples.append(sample)
        ram, disk = sample["ram"], sample["disk"]
        gpu = sample["gpu"]
        commit = sample["commit"]
        if not ram["total"] or ram["free"] / ram["total"] < self.min_ram:
            self.failure = "Réserve de RAM sous le seuil."
        elif disk.get("free", 0) < self.min_disk:
            self.failure = "Espace disque sous le seuil."
        elif commit and commit["free_gib"] < 2:
            self.failure = "Marge d'engagement mémoire sous 2 Gio."
        elif gpu.get("vram_used") is not None and gpu["vram_total"] - gpu["vram_used"] < 0.125:
            self.failure = "Marge VRAM sous 128 Mio."

    def check(self):
        if self.failure:
            raise ResourceLimit(self.failure)

    def pause_background(self):
        if self.failure:
            return True
        if not self.samples:
            return False
        sample = self.samples[-1]
        ram, gpu = sample["ram"], sample["gpu"]
        if ram["total"] and ram["free"] / ram["total"] < self.min_ram + 0.05:
            return True
        return gpu.get("vram_used") is not None and gpu["vram_total"] - gpu["vram_used"] < 0.25

    def __enter__(self):
        self._sample()
        self.check()
        self.thread = threading.Thread(target=self._loop, name="labo-ressources", daemon=True)
        self.thread.start()
        return self

    def _loop(self):
        try:
            while not self.stop.wait(self.interval) and not self.failure:
                self._sample()
        except Exception as exc:
            self.failure = f"Mesure matérielle interrompue ({exc})."

    def __exit__(self, *_):
        self.stop.set()
        self.thread.join()


@dataclass(order=True)
class Job:
    priority: tuple[bool, int]
    order: int
    agent: str = field(compare=False)
    work: Callable[[], object] = field(compare=False)
    future: Future = field(compare=False, default_factory=Future)
    secondary: bool = field(compare=False, default=False)


class Scheduler:
    """Registre et file par priorité. Le projet actif suspend les travaux secondaires."""
    def __init__(self, agents, guard, workers, project):
        self.project = project
        self.guard = guard
        self.states = dict.fromkeys(agents, "COLD")
        self.events = deque(maxlen=4096)
        self._queue = []
        self._order = count()
        self._lock = threading.RLock()
        self._active_project = False
        self._executor = ThreadPoolExecutor(max_workers=workers, thread_name_prefix="labo-agent")

    def _state(self, name, state, detail=None):
        with self._lock:
            self.states[name] = state
            self.events.append({"time": time.time(), "agent": name, "state": state, "detail": detail})

    def submit(self, agent, work, priority=10, project=None):
        with self._lock:
            secondary = project is not None and project != self.project
            job = Job((secondary, priority), next(self._order), agent, work, secondary=secondary)
            defer = secondary and (self._active_project or self.guard.pause_background())
            self._state(agent, "PAUSED" if defer else "WARM")
            heappush(self._queue, job)
            return job.future

    def _execute(self, job):
        if not job.future.set_running_or_notify_cancel():
            return
        try:
            self.guard.check()
            self._state(job.agent, "ACTIVE")
            value = job.work()
            self.guard.check()
        except Exception as exc:
            self._state(job.agent, "PAUSED", str(exc))
            job.future.set_exception(exc)
        else:
            self._state(job.agent, "HOT")
            job.future.set_result(value)

    def drain(self, active_project=True):
        """Exécute le lot actif. Les tâches secondaires en attente restent dans la file."""
        with self._lock:
            self._active_project = active_project
            workers = []
            while self._queue:
                if self._queue[0].secondary and (active_project or self.guard.pause_background()):
                    for job in self._queue:
                        self._state(job.agent, "PAUSED")
                    break
                workers.append(self._executor.submit(self._execute, heappop(self._queue)))
        for worker in workers:
            worker.result()

    def close(self):
        self._executor.shutdown(wait=True)
        with self._lock:
            for job in self._queue:
                job.future.cancel()
            self._queue.clear()
            for agent in self.states:
                self._state(agent, "SLEEP")


class ModelPool:
    """Une seule instance d'inférence par campagne, mutualisée entre ses consommateurs."""
    def __init__(self, open_model):
        self._open_model = open_model
        self._lock = threading.Lock()
        self._model = None

    @contextmanager
    def lease(self):
        with self._lock:
            if self._model is None:
                self._model = self._open_model()
            yield self._model

    def close(self):
        with self._lock:
            if self._model is not None:
                self._model.close()
                self._model = None


@dataclass(frozen=True)
class AccessTier:
    level: int
    title: str
    execute: Callable[[str], object]


class Cascade:
    """Escalade bornée entre les niveaux qui ont une implémentation disponible."""
    def __init__(self, tiers, guard, journal):
        self.tiers = sorted(tiers, key=lambda tier: tier.level)
        levels = [tier.level for tier in self.tiers]
        if not levels or len(levels) != len(set(levels)) or any(not 0 <= level <= 4 for level in levels):
            raise ValueError("Configurer des niveaux uniques compris entre L0 et L4.")
        self.guard = guard
        self.journal = journal

    def execute(self, task, accepts, min_level=0, max_level=4):
        for tier in self.tiers:
            if not min_level <= tier.level <= max_level:
                continue
            self.guard.check()
            started = time.perf_counter()
            error = None
            try:
                value = tier.execute(task)
                if not accepts(value):
                    error = "Le résultat ne satisfait pas le contrôle."
            except ResourceLimit:
                raise
            except (OSError, RuntimeError, ValueError) as exc:
                error = str(exc)
            self.guard.check()
            event = {"level": tier.level, "name": tier.title, "elapsed_s": time.perf_counter() - started,
                     "accepted": error is None, "error": error}
            append_event(self.journal, event)
            if error is None:
                return value
        raise RuntimeError("Les niveaux disponibles n'ont fourni aucun résultat validé.")


class ProjectMemory:
    """Mémoire de préparation indexée par révision du projet et tokenizer."""
    def __init__(self, version, capacity=8):
        self.version = version
        self.capacity = capacity
        self._entries = OrderedDict()
        self.hits = 0

    def get(self, key, build, use_cache):
        full_key = (self.version, key)
        if use_cache and full_key in self._entries:
            self.hits += 1
            self._entries.move_to_end(full_key)
            return self._entries[full_key]
        value = build()
        if use_cache:
            self._entries[full_key] = value
            if len(self._entries) > self.capacity:
                self._entries.popitem(last=False)
        return value


def append_event(path, row):
    with path.open("a", encoding="utf-8") as file:
        file.write(json.dumps(row, ensure_ascii=False) + "\n")
        file.flush()
