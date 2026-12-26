"""Comparaison à la demande et restauration conditionnelle des corrections du Hub."""
from contextlib import contextmanager
import difflib
import json
import msvcrt
import os
from pathlib import Path
import re
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
import corrections as fixes
from relecture_repos import BASE, Interrupted, atomic, project_id


@contextmanager
def exclusive(dest):
    with (dest/"actions.lock").open("a+b") as lock:
        lock.seek(0)
        try:
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        except OSError:
            raise Interrupted() from None
        yield


def vault(dest, tid, digest, suffix):
    if (dest.resolve() != dest or not re.fullmatch("[0-9a-f]{32}", tid)
            or not re.fullmatch("[0-9a-f]{64}", digest)):
        raise ValueError("Identifiant ou empreinte invalide.")
    file = dest/"sauvegardes"/tid/(digest + suffix)
    if file.resolve() != file:
        raise ValueError("Lien de sauvegarde refusé.")
    return file


def verify(file, digest):
    if file.stat().st_size > fixes.MAX or file.stat().st_nlink != 1:
        raise ValueError("Sauvegarde non admissible.")
    raw = file.read_bytes()
    if fixes.digest(raw) != digest:
        raise ValueError("Empreinte de sauvegarde incorrecte.")
    return raw


def archive(dest, tid, data):
    sha = fixes.digest(data)
    file = vault(dest, tid, sha, ".apres")
    if not file.exists():
        with file.open("xb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
    verify(file, sha)


def versions(folder, dest, tid, after):
    row = fixes.read(dest/"corrections.json")[tid]
    ref = fixes.read(dest/"agents.json")[tid]
    if (dest.name != project_id(folder) or ref["name"] != row["name"] or row["after"] != after
            or row["state"] not in ("termine", "sync", "annule")):
        raise ValueError("Correction non disponible ou modifiée. Rouvre l’historique.")
    sha = row.get("before", Path(row["backup"]).stem)
    backup = vault(dest, tid, sha, ".bak")
    if dest/row["backup"] != backup:
        raise ValueError("Chemin de sauvegarde invalide.")
    original = verify(backup, sha)
    try:
        path, current = fixes.source(folder, row["name"])
    except (OSError, ValueError):
        path, current = None, None
    file = vault(dest, tid, after, ".apres")
    if file.exists():
        changed = verify(file, after)
    elif current is not None and fixes.digest(current) == after:
        changed = current
    else:
        raise ValueError("Ancienne correction sans copie après modification. Source différente, restauration bloquée.")
    return row, path, original, changed, current


def action(folder, dest, tid, after, restore=False):
    with exclusive(dest):
        row, path, original, changed, current = versions(folder, dest, tid, after)
        allowed = current == changed and row["state"] == "termine"
        if not restore:
            def lines(data):
                return data.decode("utf-8-sig").splitlines()
            diff = difflib.unified_diff(lines(original), lines(changed), "Avant", "Après", n=3, lineterm="")
            message = {"annule":"Original déjà restauré.", "sync":"Synchronisation en attente."}.get(
                row["state"], "Version actuelle modifiée. Restauration bloquée.")
            return dict(ready=allowed, text="\n".join(diff)[:100000], note=(
                "La restauration remet le fichier dans son état initial et conserve les deux versions." if allowed else message))
        if not allowed:
            raise ValueError("Le fichier a changé ou a déjà été restauré. Aucune écriture.")
        if fixes.mini_agents.qwen_busy():
            raise ValueError("Qwen est actif. Réessaie à la fin de la réponse.")
        archive(dest, tid, changed)
        holds = fixes.read(dest/"restaures.json")
        holds[row["name"]] = fixes.digest(original)
        atomic(dest/"restaures.json", json.dumps(holds))
        fixes.replace(path, changed, original)
        if path.read_bytes() != original:
            raise ValueError("Le fichier a changé pendant la vérification. Vérifie la source.")
        row.update(state="annule", fixed=row["date"], info="Restauration manuelle. Correction automatique suspendue sur cette version.")
        fixes.record(dest, tid, row)
        return dict(ready=False, note="Original restauré et vérifié. Les deux versions sont conservées.", text="")


def migrate(folder, dest, guard):
    marker = dest/"versions-v1"
    if marker.exists():
        return
    for tid, row in fixes.read(dest/"corrections.json").items():
        guard.is_set()
        if row.get("state") == "termine" and row.get("backup"):
            try:
                _, _, _, changed, _ = versions(folder, dest, tid, row["after"])
                archive(dest, tid, changed)
            except (ValueError, KeyError, OSError):
                continue
    marker.touch()


if __name__ == "__main__":
    try:
        op, key, tid, after = sys.argv[1:]
        if not re.fullmatch("[a-f0-9]{20}", key) or op not in ("diff", "restore"):
            raise ValueError("Sélection invalide.")
        dest = BASE/key
        folder = Path(fixes.read(dest/"etat.json")["folder"])
        if op == "restore":
            from repos_hub import active
            if active() != folder:
                raise ValueError("Projet actif différent. Restauration annulée.")
        result = action(folder, dest, tid, after, op == "restore")
    except Interrupted:
        result = dict(note="Projet en cours de modification. Réessaie dans un instant.")
    except (KeyError, OSError, TypeError, ValueError) as error:
        result = dict(note=str(error) if type(error) is ValueError else "Versions indisponibles. Vérifie le journal.")
    print(json.dumps(result, ensure_ascii=True))
