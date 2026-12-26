"""Relecture locale au repos. Aucune exécution des fichiers examinés."""
import ast
import hashlib
import http.client
import json
from pathlib import Path
import re
import sys
import time
import warnings

sys.path.insert(0, str(Path(__file__).resolve().parent))
import veille
import cartographe
import langages
from mini_agents import LOCKS

BASE = LOCKS / "Relectures"
RULES = {
    "syntaxe": "Syntaxe Python invalide. Vérifier la ligne et la version de Python.",
    "defaut": "Argument mutable partagé entre appels. Vérifier si une modification persiste.",
    "cle": "Clé de dictionnaire répétée. La seconde valeur écrase la première.",
    "zero": "Division ou modulo par zéro. Tester le chemin concerné.",
    "assert": "Assertion portant sur un tuple non vide, toujours vrai. Vérifier les parenthèses.",
    "except": "Exception trop large ignorée. Vérifier si une erreur importante peut passer inaperçue.",
    "inaccessible": "Instruction après une sortie inconditionnelle. Vérifier l’indentation.",
    "conflit": "Marqueurs de conflit de fusion encore présents. Vérifier les deux versions.",
    "nan": "Comparaison directe avec NaN. Vérifier avec Number.isNaN.",
    "gd": "Ancienne syntaxe GDScript. Vérifier la migration du script vers Godot 4.",
    "js_type": "Comparaison typeof incorrecte. Vérifier le nom du type et les guillemets.",
}
VERSION = 4


def python_issues(text):
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            tree = ast.parse(text)
            # Compilation sans exécution pour les erreurs de portée (return hors fonction, etc.).
            compile(tree, "<source>", "exec", dont_inherit=True)
    except SyntaxError as exc:
        yield "syntaxe", exc.lineno or 1
        return
    for node in ast.walk(tree):
        if isinstance(node, ast.arguments):
            for arg in node.defaults + node.kw_defaults:
                if isinstance(arg, (ast.List, ast.Dict, ast.Set)):
                    yield "defaut", arg.lineno
        elif isinstance(node, ast.Dict):
            seen = set()
            for k in node.keys:
                if isinstance(k, ast.Constant):
                    if k.value in seen:
                        yield "cle", k.lineno
                    seen.add(k.value)
        elif (isinstance(node, ast.BinOp) and isinstance(node.op, (ast.Div, ast.FloorDiv, ast.Mod))
              and isinstance(node.right, ast.Constant) and node.right.value == 0
              and not (isinstance(node.left, ast.Constant) and isinstance(node.left.value, (str, bytes)))):
            yield "zero", node.lineno
        elif isinstance(node, ast.Assert) and isinstance(node.test, ast.Tuple) and node.test.elts:
            yield "assert", node.lineno
        elif (isinstance(node, ast.ExceptHandler) and len(node.body) == 1 and isinstance(node.body[0], ast.Pass)
              and (node.type is None or isinstance(node.type, ast.Name) and node.type.id in ("Exception", "BaseException"))):
            yield "except", node.lineno
        for field in ("body", "orelse", "finalbody"):
            body = getattr(node, field, None)
            if isinstance(body, list):
                for a, b in zip(body, body[1:]):
                    if isinstance(a, (ast.Return, ast.Raise, ast.Break, ast.Continue)):
                        yield "inaccessible", b.lineno
                        break


def issues(name, text, godot4, guard=None):
    lines = text.splitlines()
    start = next((i for i, s in enumerate(lines) if s.startswith("<<<<<<< ")), None)
    if start is not None and "=======" in lines[start:] and any(s.startswith(">>>>>>> ") for s in lines[start:]):
        yield "conflit", start + 1
        return
    suffix = Path(name).suffix.lower()
    if suffix == ".py":
        yield from python_issues(text)
    elif suffix in langages.JS or (suffix==".gd" and godot4):
        yield from langages.analyse(name,text,godot4,guard=guard)[0]


def atomic(path, text):
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(text, encoding="utf-8")
    tmp.replace(path)


def project_id(folder):
    return hashlib.sha256(str(folder).casefold().encode()).hexdigest()[:20]


def reference(name, line, rule):
    key = hashlib.sha256((name + "\0" + rule).encode()).hexdigest()[:16]
    short = name if len(name) <= 68 else "…" + name[-67:]
    return key, f"À vérifier · {short} L{line} · {RULES[rule]}"[:180]


def publish(folder, title):
    """Le Labo est le seul écrivain du Suivi. Une révision concurrente sera réessayée."""
    ident = project_id(folder)
    file = LOCKS.parent / "LaboLLM/suivi-projets.json"
    records = json.loads(file.read_bytes()) if file.exists() else {}
    row = records.get(ident, {})
    if any(t["title"] == title and t["state"] != "done" for t in row.get("tasks", [])):
        return True
    payload = dict(op="task", id=ident, rev=row.get("rev", 0), task=dict(title=title, state="todo"))
    conn = http.client.HTTPConnection("127.0.0.1", 8765, timeout=2)
    try:
        conn.request("POST", "/api/workspace", json.dumps(payload), {"Content-Type": "application/json"})
        response = conn.getresponse()
        if response.status != 200 or json.loads(response.read(4096)).get("id") != ident:
            return False
        previous = {t["id"] for t in row.get("tasks", [])}
        data = json.loads(file.read_bytes())[ident]
        created = [t["id"] for t in data["tasks"] if t["id"] not in previous and t["title"] == title]
        return created[0] if len(created)==1 else True
    finally:
        conn.close()


class Interrupted(Exception):
    pass


def review(folder, dest, guard):
    guard.check()
    if (folder == Path.home() or folder.parent == folder or not folder.is_absolute()
            or folder.anchor.startswith("\\") or folder.resolve() != folder
            or folder in {Path.home() / x for x in ("Desktop", "Documents", "Downloads", "Desktop/PROJETS")}):
        raise ValueError("Choisis un dossier de projet local plus précis.")
    dest.mkdir(parents=True, exist_ok=True)
    from historique import exclusive
    with exclusive(dest):
        return _review(folder, dest, guard)


def _review(folder, dest, guard):
    import inspection
    import performance_hub as perf
    import observatoire
    from historique import migrate
    state = dest / "etat.json"
    old = json.loads(state.read_bytes()) if state.exists() else {}
    if old and old["folder"] != str(folder):
        raise ValueError("Projet différent du rapport.")
    projects = {}
    def is_gd4(name):
        return name.lower().endswith(".gd") and langages.godot_project(folder,name,projects)
    mapping = not (dest/"carte.off").exists()
    reviewing = not (dest/"pause").exists()
    version = [VERSION, mapping, reviewing]
    cache = old.get("files", {}) if old.get("version") == version else {}
    before = {name: (tuple(info["stamp"]), None) for name, info in cache.items() if info.get("gd4") == is_gd4(name)
              and (not info.get("scene") or "costs" in info["scene"])}
    snapshot, skipped = veille.snapshot(folder, before, guard, scenes=reviewing)
    files, current = {}, []
    for name, (stamp, text) in sorted(snapshot.items()):
        guard.is_set()
        if text is None:
            files[name] = cache[name]
        else:
            try:
                gd4 = is_gd4(name)
                findings = sorted(set(issues(name, text, gd4, guard)), key=lambda pair: pair[1]) if reviewing else []
            except (RecursionError, ValueError, OverflowError):
                skipped += 1
                continue
            files[name] = dict(stamp=stamp, gd4=gd4, findings=findings, index=cartographe.extract(name, text) if mapping else [])
            if reviewing and Path(name).suffix.lower() in inspection.GODOT:
                files[name]["scene"] = inspection.metadata(name, text, guard)
        for rule, line in files[name]["findings"]:
            current.append((name, line, rule))
    guard.check()
    rebuild = files != cache or old.get("links") != 1 or old.get("skipped") != skipped
    if mapping and (rebuild or not (dest/"carte.tsv").exists()):
        index = perf.graph_index(folder, files, guard, cartographe.build(files, skipped, guard))
        guard.check()
        atomic(dest / "carte.tsv", index)
    if not reviewing:
        old.update(folder=str(folder), files=files, version=version, skipped=skipped, links=1)
        atomic(state, json.dumps(old, ensure_ascii=False))
        return {"pending": 0}
    if rebuild or not (dest/"optimisation.txt").exists():
        costs, analysis = perf.performance_report(files, guard)
        atomic(dest/"optimisation.txt", analysis)
        atomic(dest/"optimisation.count", str(costs))
    migrate(folder, dest, guard)
    extra, learned = observatoire.update(folder, dest, files, cache, old, current, skipped, guard)
    guard.check()
    posted = set(old.get("posted", []))
    # Un point par fichier et règle pour éviter les séries de tâches identiques.
    tasks, origins = {}, {}
    report = ["RELECTURE AU REPOS   /   " + folder.name, time.strftime("%d/%m/%Y à %H:%M"),
              f"{len(files)} fichiers contrôlés · {skipped} ignorés · {len(current) + len(extra['broken'])} points à vérifier",
              "Contrôles statiques. Chaque signalement doit être confirmé avant correction.", ""]
    for name, line, rule in current:
        key, title = reference(name, line, rule)
        tasks.setdefault(key, title)
        origins[key] = (name,rule)
        report.extend([f"{name}   /   ligne {line}", RULES[rule]])
        if rule in learned:
            report.append("Solution déjà testée ici · " + observatoire.LESSONS[rule])
        report.append("")
    for name, line, label in extra["broken"]:
        key = reference(name, line, "gd")[0] + "-scene"
        tasks.setdefault(key, f"Godot · {name[-64:]} L{line} · {label}"[:180])
    if extra["broken"]:
        report.append(f'{len(extra["broken"])} références à vérifier dans le panneau Godot.')
    if extra["risks"]:
        report.append(f'{len(extra["risks"])} fichiers à vérifier dans le panneau Régressions.')
    if not current and not extra["broken"] and not extra["risks"]:
        report.append("Aucun problème repéré par les contrôles activés.")
    atomic(dest / "rapport.txt", "\n".join(report) + "\n")
    # Les tâches validées ou supprimées ne sont pas recréées à chaque passage.
    posted.intersection_update(tasks)
    saved = dict(links=1, folder=str(folder), version=version, skipped=skipped, files=files, count=len(current) + len(extra["broken"]), **extra)
    def save():
        saved.update(posted=sorted(posted), pending=len(tasks)-len(posted))
        atomic(state, json.dumps(saved, ensure_ascii=False))
        atomic(dest / "bilan.txt", f"{time.strftime('%d/%m à %H:%M')}   ·   {len(files)} fichiers   ·   "
               f"{saved['count']} à vérifier   ·   " + (f"{saved['pending']} en attente de suivi" if saved["pending"] else "Suivi à jour")
               + (f"   ·   {skipped} ignorés" if skipped else ""))
    save()
    for key in [k for k in tasks if k not in posted][:5]:
        guard.check()
        try:
            created = publish(folder, tasks[key])
            if not created:
                break
            if isinstance(created, str) and key in origins:
                from corrections import register
                register(dest, created, *origins[key], tasks[key])
        except (OSError, ValueError, http.client.HTTPException):
            break
        posted.add(key)
        save()
    return saved
