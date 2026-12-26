"""Tableau local par projet. Les rapports ne contiennent aucun extrait de code."""
from datetime import datetime, timedelta
import json
from pathlib import Path
import re
import inspection
from relecture_repos import RULES, atomic

LESSONS = {
    "except": "Cibler l’exception attendue et journaliser son type au lieu de l’ignorer.",
    "assert": "Séparer la condition du message de l’assertion, sans créer de tuple.",
    "gd": "Employer la syntaxe Godot 4 et vérifier le script avec le moteur du projet.",
    "nan": "Utiliser Number.isNaN pour tester NaN en JavaScript.",
    "js_type": "Comparer typeof à un nom de type JavaScript entre guillemets.",
}


def read(path, default=None):
    if not path.is_file():
        return {} if default is None else default
    return json.loads(path.read_bytes())


def save(path, data):
    text = json.dumps(data, ensure_ascii=False)
    if not path.exists() or path.read_text(encoding="utf-8") != text:
        atomic(path, text)


def memory(dest, entries=None):
    entries = entries if entries is not None else read(dest/"corrections.json")
    refs = read(dest/"agents.json")
    history, learned = [], {}
    for tid, row in reversed(list(entries.items())):
        if row.get("state") not in ("termine", "sync", "annule") or not row.get("backup"):
            continue
        history.append(dict(id=tid, date=row["date"], name=row["name"], status=row["state"],
                            after=row["after"], info=row["info"]))
        rule = refs.get(tid, {}).get("rule")
        if row["state"] == "termine" and rule in LESSONS:
            learned.setdefault(rule, []).append(row)
    lines = ["SOLUTIONS VALIDÉES   /   PROJET LOCAL", "Seules les corrections testées et conservées alimentent ces repères.", ""]
    hints = {}
    for rule, rows in learned.items():
        lines.extend([RULES[rule], "→ " + LESSONS[rule], f"{len(rows)} correction(s) testée(s)"])
        for row in rows:
            lines.append(row["date"] + "   /   " + row["name"])
            if len(hints) < 64:
                hints.setdefault(Path(row["name"]).name.lower(), LESSONS[rule])
        lines.append("")
    if not learned:
        lines.append("Aucune solution validée pour le moment.")
    save(dest/"versions.json", history)
    save(dest/"solutions.json", hints)
    atomic(dest/"solutions.txt", "\n".join(lines))
    dashboard = dest/"observatoire.json"
    if dashboard.exists():
        stats = read(dashboard)
        stats.update(lessons=len(learned), versions=len(history))
        save(dashboard, stats)
    return learned, history


def morning(dest, now=None):
    now = now or datetime.now()
    end = now.replace(hour=7, minute=0, second=0, microsecond=0)
    if now < end:
        end -= timedelta(days=1)
    start = end - timedelta(hours=12)
    stamp = end.strftime("%Y-%m-%d")
    marker = dest/"matin.date"
    if marker.exists() and marker.read_text(encoding="utf-8") == stamp and (dest/"matin.txt").exists():
        return
    events = [e for e in read(dest/"passages.json", []) if start.timestamp() <= e["at"] < end.timestamp()]
    lines = [f"RAPPORT DU {end:%d/%m/%Y}   /   {start:%d/%m} 19 h → {end:%d/%m} 07 h", ""]
    if events:
        last = events[-1]
        lines.extend([f"{len(events)} contrôles   ·   dernier passage à {datetime.fromtimestamp(last['at']):%H:%M}",
                      f"{last['files']} fichiers   ·   {last['issues']} alertes   ·   {last['godot']} points Godot",
                      f"{last['risks']} fichiers à revoir pour régression possible", *last.get("details", [])])
    else:
        lines.append("Aucun contrôle enregistré cette nuit. L’état du projet reste à vérifier.")
    lines.extend(["", "INTERVENTIONS"])
    count = 0
    for row in read(dest/"corrections.json").values():
        for when, label in ((row.get("fixed"), "Corrigé et testé"), (row["date"], {
                "termine":"Corrigé et testé", "manuel":"À examiner", "sync":"Testé, suivi en attente",
                "annule":"Restauré sur demande", "retour":"Retour automatique"}.get(row["state"]))):
            if when and label and start <= datetime.strptime(when, "%d/%m/%Y %H:%M") < end:
                lines.append(f"{when[-5:]}   ·   {label}   /   {row['name']}")
                count += 1
    if not count:
        lines.append("Aucune intervention enregistrée.")
    body = "\n".join(lines)
    atomic(dest/("matin-" + stamp + ".txt"), body)
    atomic(dest/"matin.txt", body)
    atomic(marker, stamp)


def mornings(base, available=None):
    today = datetime.now().replace(hour=7, minute=0, second=0, microsecond=0)
    if datetime.now() < today:
        return
    stamp = today.strftime("%Y-%m-%d")
    for dest in base.iterdir():
        if (re.fullmatch("[0-9a-f]{20}", dest.name) and dest.is_dir() and dest.resolve() == dest
                and not (dest/"pause").exists() and (dest/"passages.json").exists()):
            try:
                marker = dest/"matin.date"
                if marker.is_file() and marker.read_text(encoding="utf-8") == stamp:
                    continue
                if available and not available():
                    break
                morning(dest)
            except (OSError, ValueError, KeyError, TypeError):
                continue


def update(folder, dest, files, cache, old, current, skipped, guard):
    count, broken = inspection.inspect(folder, files, guard)
    prior = old.get("risks", {}) if cache else {}
    known = {(n, label) for n, _, label in old.get("broken", [])}
    outstanding = {(name, label) for name, risk in prior.items() for _, label in risk.get("scene", [])}
    new = [[n, i, label] for n, i, label in broken if cache and "broken" in old
           and ((n, label) not in known or (n, label) in outstanding)]
    risks = inspection.deviations(files, cache, prior, new, skipped, guard)
    guard.check()
    learned, history = memory(dest)
    gd = ["GODOT   /   RESSOURCES ET SIGNAUX", f"{count} fichiers Godot   ·   {len(broken)} références à vérifier",
          "Analyse statique. Les UID, l’héritage et les nœuds créés à l’exécution peuvent modifier le résultat.", ""]
    gd.extend(f"{n}   L{i}   /   {label}" for n, i, label in broken[:500])
    if len(broken)>500:
        gd.append("Affichage limité aux 500 premiers points.")
    if not count:
        gd.append("Aucun fichier .gd, .tscn ou .tres dans le périmètre analysé.")
    atomic(dest/"godot.txt", "\n".join(gd))
    lines = ["RÉGRESSIONS POSSIBLES   /   COMPARAISON LOCALE",
             "Les suppressions volontaires et renommages sont à confirmer. Aucun script du projet n’est exécuté.", ""]
    if not cache:
        lines.append("Référence initiale enregistrée. Comparaison au prochain passage.")
    elif not risks:
        lines.append("Aucun écart détecté par les contrôles actifs.")
    for name, risk in risks.items():
        lines.append(name)
        if risk.get("missing"):
            lines.append("  Fichier absent depuis le dernier contrôle.")
        if risk.get("removed"):
            lines.append("  Symboles disparus   /   " + ", ".join(risk["removed"]))
        lines.extend("  Nouvelle alerte   /   " + RULES[r] for r in risk.get("added", []))
        lines.extend(f"  L{i}   /   {label}" for i, label in risk.get("scene", []))
        lines.append("")
    atomic(dest/"regressions.txt", "\n".join(lines)[:100000])
    now = datetime.now()
    events = read(dest/"passages.json", [])
    details = [f"• {n} L{i}   /   {RULES[r]}" for n, i, r in current[:5]]
    details.extend(f"• {n} L{i}   /   {label}" for n, i, label in broken[:3])
    details.extend(f"• À revoir   /   {n}" for n in list(risks)[:3])
    if not events or int(now.timestamp()//60) != int(events[-1]["at"]//60):
        events.append({})
    events[-1] = dict(at=now.timestamp(), files=len(files), issues=len(current), godot=len(broken),
                      risks=len(risks), details=details)
    save(dest/"passages.json", events[-240:])
    morning(dest, now)
    save(dest/"observatoire.json", dict(godot=count, broken=len(broken), risks=len(risks),
        reference=not bool(cache), lessons=len(learned), versions=len(history), date=now.strftime("%d/%m   %H:%M")))
    return dict(broken=broken, risks=risks), learned
