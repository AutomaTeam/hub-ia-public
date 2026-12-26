"""Réveil local de la file des agents. Ne réveille jamais la machine elle-même."""
import ctypes
import http.client
import json
import msvcrt
import os
from pathlib import Path
import subprocess
import sys
import time

sys.path.insert(0,str(Path(__file__).resolve().parent))
import corrections as fixes
from relecture_repos import BASE, LOCKS, Interrupted, atomic, project_id, review

ROOT = Path(__file__).resolve().parents[2]


def work():
    if fixes.OFF.exists():
        return
    if (LOCKS/"mode.txt").exists() and (LOCKS/"mode.txt").read_text(encoding="utf-8-sig").strip()=="pause":
        return
    from repos_hub import enabled
    for dest in BASE.iterdir():
        if not dest.is_dir() or dest.is_symlink() or dest.resolve()!=dest:
            continue
        try:
            if not (dest/"etat.json").is_file():
                continue
            data=fixes.read(dest/"etat.json")
            folder=Path(data["folder"])
            if (not folder.is_absolute() or folder.anchor.startswith("\\") or project_id(folder)!=dest.name
                    or not enabled(folder,dest) or (dest/"pause").exists() or (dest/"corrections.off").exists()
                    or folder in (Path.home(),Path.home()/"Desktop",Path.home()/"Desktop/PROJETS") or folder.resolve()!=folder):
                continue
            if data.get("pending"):
                yield folder,dest,None
            for job in fixes.pending(folder,dest):
                yield folder,dest,job
        except (KeyError,ValueError,OSError,TypeError):
            continue


def labo():
    con=http.client.HTTPConnection("127.0.0.1",8765,timeout=2)
    try:
        con.request("GET","/api/hub/status")
        r=con.getresponse()
        data=json.loads(r.read(1048576))
        return r.status==200 and "current" in data and not data["current"] and (data.get("tuner") or {}).get("status")!="en cours"
    except ConnectionRefusedError:
        marker=BASE/"labo.txt"
        if not marker.exists() or time.time()-marker.stat().st_mtime>120:
            script=ROOT/"Labo LLM/labo.py"
            subprocess.Popen([sys.executable,str(script),"--serveur"],cwd=script.parent,creationflags=subprocess.CREATE_NO_WINDOW)
            marker.touch()
        return False
    finally:
        con.close()


_attempts = {}


def step(process):
    from repos_hub import Rest
    # Une source verrouillée ou modifiée ne doit pas bloquer les autres tâches.
    def key(job):
        return (job[0],job[2][0]["id"] if job[2] else "")
    now=time.monotonic()
    job=min((j for j in work() if _attempts.get(key(j),0)<=now),
            key=lambda j:_attempts.get(key(j),0),default=None)
    if not job or not labo():
        return
    folder,dest,pair=job
    _attempts[key(job)] = now+120
    guard=Rest(process,folder,dest,repair=True)
    guard.check()
    if not pair:
        review(folder,dest,guard)
        return folder
    try:
        atomic(dest/"action.txt","Vérification en cours")
        changed=fixes.process(folder,dest,*pair,guard)
        if changed:
            _attempts.pop(key(job),None)
            # Actualiser les alertes et la carte, même pour un projet en arrière-plan.
            review(folder,dest,guard)
            return folder
    finally:
        (dest/"action.txt").unlink(missing_ok=True)


def awake():
    # Le verrou de l’agent est maintenu durant toute la vie du Hub.
    if not BASE.exists():
        return False
    with (BASE/"repos.lock").open("a+b") as lock:
        lock.seek(0)
        try:
            msvcrt.locking(lock.fileno(),msvcrt.LK_NBLCK,1)
        except OSError:
            return False
        from repos_hub import idle,free_memory,reason,times,usage,lab_busy
        if idle()<120 or fixes.mini_agents.defer_background():
            return False
        from observatoire import mornings
        mode = LOCKS/"mode.txt"
        if mode.exists() and mode.read_text(encoding="utf-8-sig").strip()=="pause":
            return False
        mornings(BASE, lambda: idle()>=120 and not fixes.mini_agents.qwen_busy())
        if fixes.OFF.exists() or not next(work(),None):
            return False
        start=times()
        time.sleep(1)
        if reason(idle(),usage(start,times()),free_memory()) or lab_busy() or fixes.mini_agents.qwen_busy():
            return False
    # Une instance existante ne doit pas passer au premier plan.
    kernel=ctypes.windll.kernel32
    kernel.OpenMutexW.restype=ctypes.c_void_p
    handle=kernel.OpenMutexW(0x100000,False,r"Local\QwenLanceurGraphique")
    if handle:
        kernel.CloseHandle(ctypes.c_void_p(handle))
        return False
    marker=BASE/"dernier-reveil.txt"
    if marker.exists() and time.time()-marker.stat().st_mtime<600:
        return False
    script=ROOT/"Qwen pour Claude/qwen-lanceur.vbs"
    subprocess.Popen([str(Path(os.environ["SystemRoot"])/"System32/wscript.exe"),str(script),"-Reduit"],
                     cwd=script.parent,creationflags=subprocess.CREATE_NO_WINDOW | subprocess.NORMAL_PRIORITY_CLASS)
    atomic(marker,time.strftime("%d/%m/%Y %H:%M"))
    return True


if __name__=="__main__":
    awake()
