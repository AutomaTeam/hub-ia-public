"""Surveillance légère liée au processus du Hub, y compris dans la zone de notification."""
import ctypes as c
import http.client
import json
import msvcrt
from pathlib import Path
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from mini_agents import qwen_busy, defer_background, budget
from relecture_repos import BASE, Interrupted, atomic, project_id, review

PREFS = Path.home() / ".claude-qwen/lanceur.json"
PROJECTS = Path.home() / "Desktop/PROJETS"
kernel = c.windll.kernel32
kernel.OpenProcess.restype = c.c_void_p
kernel.GetCurrentProcess.restype = c.c_void_p
kernel.WaitForSingleObject.argtypes = [c.c_void_p, c.c_uint32]
kernel.CloseHandle.argtypes = [c.c_void_p]
kernel.SetPriorityClass.argtypes = [c.c_void_p, c.c_uint32]


def active():
    folder = Path(json.loads(PREFS.read_bytes())["dossiers"][0])
    if not folder.is_absolute() or folder.anchor.startswith("\\"):
        raise ValueError("Dossier local requis.")
    return folder


def enabled(folder, dest):
    return (not (dest / "pause").exists() or ((dest / "carte.on").exists() and not (dest / "carte.off").exists())) and (
        PROJECTS in folder.parents or (dest / "autorise").exists())


def idle():
    data = (c.c_uint32 * 2)(8, 0)
    if not c.windll.user32.GetLastInputInfo(c.byref(data)):
        return 0
    return ((kernel.GetTickCount() - data[1]) & 0xffffffff) / 1000


def times():
    values = [c.c_uint64() for _ in range(3)]
    if not kernel.GetSystemTimes(*(c.byref(x) for x in values)):
        raise OSError("Charge CPU indisponible")
    return values[0].value, values[1].value + values[2].value


def free_memory():
    data = (c.c_uint64 * 8)(64)
    if not kernel.GlobalMemoryStatusEx(c.byref(data)):
        return 0
    return data[2]


def lab_busy():
    conn = http.client.HTTPConnection("127.0.0.1", 8765, timeout=1)
    try:
        conn.request("GET", "/api/hub/status")
        res = conn.getresponse()
        data = json.loads(res.read(1048576))
        return res.status != 200 or bool(data.get("current")) or (data.get("tuner") or {}).get("status") == "en cours"
    except ConnectionRefusedError:
        return False  # Les tâches resteront en attente sur disque.
    except (OSError, ValueError, http.client.HTTPException):
        return True
    finally:
        conn.close()


def reason(seconds, cpu, ram):
    from renfort import own_load
    cpu -= own_load()  # l'agent de fond cède sa place : il ne compte pas comme une activité du PC
    if seconds < 120:
        return "Attente de 2 min sans clavier ni souris"
    if cpu >= 30:
        return "Pause · CPU sollicité"
    if ram < 6 * 1024**3:
        return "Pause · moins de 6 Go libres"
    return ""


class Rest:
    def __init__(self, process, folder, dest, repair=False):
        self.repair = repair
        self.process, self.folder, self.dest = process, folder, dest
        self.last = times()
        self.next_load = time.monotonic() + 1
        self.deadline = time.monotonic() + 60
        self.check_at = 0

    def check(self):
        self.check_at = 0
        self.is_set()
        if defer_background() or qwen_busy():
            raise Interrupted()

    def is_set(self):
        now = time.monotonic()
        if now >= self.check_at:
            self.check_at = now + .25
            if (kernel.WaitForSingleObject(self.process, 0) != 258 or now >= self.deadline
                    or idle() < 120 or defer_background() or not enabled(self.folder, self.dest)
                    or (not self.repair and active() != self.folder)
                    or (self.repair and ((BASE.parent/"corrections.off").exists() or (self.dest/"pause").exists()))):
                raise Interrupted()
            if now >= self.next_load:
                current = times()
                if reason(idle(), usage(self.last, current), free_memory()):
                    raise Interrupted()
                self.last, self.next_load = current, now + 1
                if defer_background() or qwen_busy():
                    raise Interrupted()
        return False


def usage(before, after):
    return 100 * (1 - (after[0]-before[0]) / max(1, after[1]-before[1]))


def monitor(process):
    previous = times()
    last_status = None
    due = {}
    next_morning = 0
    next_task = time.monotonic() + 15
    while kernel.WaitForSingleObject(process, 10000) == 258:
        try:
            current = times()
            cpu = usage(previous, current)
            previous = current
            if time.monotonic() >= next_task:
                next_task = time.monotonic() + 30
                if not reason(idle(),cpu,free_memory()) and not defer_background() and not qwen_busy() and not lab_busy():
                    try:
                        if time.monotonic() >= next_morning:
                            from observatoire import mornings
                            mornings(BASE)
                            next_morning = time.monotonic() + 120
                        from reveil import step
                        changed = step(process)
                        if changed:
                            due = {k:v for k,v in due.items() if k[0] != changed}
                            continue
                    except Interrupted:
                        continue
                    except Exception as exc:
                        atomic(BASE/"incident.txt", time.strftime("%d/%m %H:%M · ") + type(exc).__name__)
            folder = active()
            dest = BASE / project_id(folder)
            if not enabled(folder, dest):
                last_status = None
                continue
            dest.mkdir(parents=True, exist_ok=True)
            reason_now = reason(idle(), cpu, free_memory())
            status = dest / "statut.txt"
            def show(message):
                nonlocal last_status
                if last_status != (status, message):
                    atomic(status, message)
                    last_status = (status, message)
            flags = (folder, (dest / "pause").exists(), (dest / "carte.off").exists())
            if time.monotonic() < due.get(flags, 0):
                show("En veille · contrôle planifié")
                continue
            if defer_background():
                show("Pause · priorité au PC")
                continue
            if reason_now:
                show(reason_now)
                continue
            guard = Rest(process, folder, dest)
            try:
                guard.check()
                if lab_busy():
                    show("Pause · Labo occupé")
                    continue
                show("Analyse locale en cours")
                result = review(folder, dest, guard)
                due[flags] = time.monotonic() + (120 if result["pending"] else 600 if budget() == "nuit" else 900)
                show("En veille · contrôle planifié")
            except Interrupted:
                show("Pause · activité détectée")
            except Exception as exc:
                due[flags] = time.monotonic() + 300
                atomic(dest / "bilan.txt", "Relecture interrompue · " + (str(exc) if type(exc) is ValueError else type(exc).__name__))
                show("Nouvel essai dans 5 min")
        except (ValueError, KeyError, OSError, IndexError, TypeError):
            continue


def main(pid):
    process = kernel.OpenProcess(0x100000, False, pid)  # SYNCHRONIZE uniquement
    if not process:
        return 1
    try:
        kernel.SetPriorityClass(kernel.GetCurrentProcess(), 0x40)
        BASE.mkdir(parents=True, exist_ok=True)
        with (BASE / "repos.lock").open("a+b") as lock:
            lock.seek(0)
            try:
                msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
            except OSError:
                return 2
            monitor(process)
        return 0
    finally:
        kernel.CloseHandle(process)


if __name__ == "__main__":
    sys.exit(main(int(sys.argv[1])))
