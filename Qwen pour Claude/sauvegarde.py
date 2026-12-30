"""Sauvegarde du HUB IA dans une archive .zip datee (bouton « Sauvegarder » du hub, page Reglages).

  python sauvegarde.py --destination E:/Sauvegardes [--sortie resultat.json] [--auto]

Dedans : le programme (fichiers actuels et historique git complet), les discussions Qwen et leurs reglages, la base du Labo
(copie coherente, meme si le Labo tourne), ses reglages et suites, les bilans des agents et du banc, ceux de l'Atelier,
et la liste des modeles installes pour les retelecharger.
Pas dedans : les modeles, le cache des conversations, les journaux, les discussions d'essai du dossier temporaire, et les
secrets (code du telephone, jetons Hugging Face et du juge).
L'archive est restauree pour de vrai dans un dossier temporaire avant d'etre declaree bonne ; un echec ne laisse pas de fichier
a moitie ecrit. --auto (sauvegarde de la semaine) : garde les 8 dernieres automatiques. Les autres ne sont jamais supprimees.
"""
import argparse
import contextlib
import datetime
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

SANS_FENETRE = 0x08000000 if os.name == "nt" else 0
PROGRAMME = ("Qwen pour Claude", "Labo LLM", "Installateur", "Tests")
RESTAURER = """RESTAURER LE HUB IA
===================
Programme\\              copier son contenu dans le nouveau dossier « HUB IA »
historique.bundle       historique git : git clone historique.bundle "HUB IA"
Discussions Qwen\\       copier dans %USERPROFILE%\\.claude-qwen
Données\\                copier dans « HUB IA\\Données »
modeles.json            modeles qui etaient installes (a retelecharger depuis le Labo, « Catalogue Hugging Face »)

Fermer le hub avant de copier (clic droit sur l'icone >_ pres de l'horloge > Quitter le hub). Ensuite, dans Reglages : generer un nouveau code pour
le telephone et ressaisir le jeton Hugging Face s'il y en avait un. Ils ne sont pas dans la sauvegarde.
Llama.cpp se reinstalle depuis Modeles & disque. Sur un PC neuf, commencer par « Installer Hub IA.exe ».
"""


def git(racine, *a):
    try:
        r = subprocess.run(["git", "-C", str(racine), "-c", "core.quotepath=off", *a], capture_output=True, creationflags=SANS_FENETRE)
        return r.stdout if r.returncode == 0 else None
    except OSError:
        return None


def fichiers(base, sauf_dossiers=(), garder=None):
    """Fichiers de base, sans entrer dans les dossiers exclus ni suivre les liens et jonctions."""
    for d, sous, noms in os.walk(base):
        sous[:] = [s for s in sous if s not in sauf_dossiers and s != "__pycache__" and not os.path.islink(os.path.join(d, s))
                   and not getattr(os.path, "isjunction", lambda _: False)(os.path.join(d, s))]
        for n in noms:
            f = Path(d) / n
            if garder is None or garder(f):
                yield f


def sans_secrets(chemin):
    d = json.loads(chemin.read_text(encoding="utf-8-sig"))
    for k in ("remote_code", "hf_token"):
        if k in d:
            d[k] = ""
    if isinstance(d.get("judge"), dict) and "api_key" in d["judge"]:
        d["judge"]["api_key"] = ""
    return json.dumps(d, ensure_ascii=False, indent=2)


def est_essai(nom_projet):
    """Discussion ouverte dans le dossier temporaire (banc agent, essais) : jamais reprise ensuite."""
    temps = (tempfile.gettempdir(), os.path.join(os.environ.get("LOCALAPPDATA") or tempfile.gettempdir(), "Temp"))
    return any(nom_projet.lower().startswith(re.sub(r"[^A-Za-z0-9]", "-", t).lower()) for t in temps)


def modeles(dossier):
    liste = []
    for d in sorted(p for p in dossier.glob("*") if p.is_dir()):
        m = {"dossier": d.name, "fichiers": {f.name: f.stat().st_size for f in sorted(d.glob("*.gguf"))}}
        with contextlib.suppress(OSError, ValueError):
            m["source"] = json.loads((d / "installed.json").read_text(encoding="utf-8-sig"))
        if m["fichiers"]:
            liste.append(m)
    return liste


def essayer(archive, attendus):
    """Restauration d'essai : tout est extrait dans un dossier temporaire, puis la base, l'historique et les JSON sont ouverts."""
    with tempfile.TemporaryDirectory(prefix="hub-restauration-", ignore_cleanup_errors=True) as tmp:
        long = "\\\\?\\" if os.name == "nt" else ""        # chemins de plus de 260 caracteres
        t = Path(long + os.path.realpath(tmp))
        with zipfile.ZipFile(archive) as z:
            taille = sum(i.file_size for i in z.infolist())
            if shutil.disk_usage(tmp).free < taille * 1.2 + 1e9:
                if z.testzip() or len(z.namelist()) != attendus:
                    raise RuntimeError("archive illisible après écriture")
                return "archive relue, mais pas assez de place pour un essai de restauration"
            z.extractall(t)                 # verifie aussi le CRC de chaque fichier
            for i in z.infolist():
                f = t / i.filename
                if not f.is_file() or f.stat().st_size != i.file_size:
                    raise RuntimeError(f"restauration incomplète : {i.filename}")
            if len(z.namelist()) != attendus:
                raise RuntimeError("fichiers manquants dans l'archive")
        base = t / "Données" / "LaboLLM" / "labo.db"
        if base.exists():
            with contextlib.closing(sqlite3.connect(str(base))) as c:
                if c.execute("pragma integrity_check").fetchone()[0] != "ok":
                    raise RuntimeError("la base du Labo restaurée est abîmée")
        for f in (t / "modeles.json", t / "Données" / "LaboLLM" / "reglages.json"):
            if f.exists():
                json.loads(f.read_text(encoding="utf-8-sig"))
        paquet = Path(tmp) / "historique.bundle"
        if paquet.exists():
            r = subprocess.run(["git", "clone", "-q", "--bare", str(paquet), str(Path(tmp) / "historique.git")], capture_output=True, creationflags=SANS_FENETRE)
            if r.returncode:
                raise RuntimeError("l'historique git restauré est illisible")
    return ""


AUTO = re.compile(r"^Hub IA \d{4}-\d\d-\d\d \d\dh\d\dm\d\d \(auto\)\.zip$")


def sauvegarder(racine, config, destination, auto=False, garder=8):
    racine, config, destination = Path(racine), Path(config), Path(destination)
    donnees, avis, conversations = racine / "Données", [], 0
    destination.mkdir(parents=True, exist_ok=True)
    cible = destination / f"Hub IA {datetime.datetime.now():%Y-%m-%d %Hh%Mm%S}{' (auto)' if auto else ''}.zip"
    partiel = cible.with_suffix(".partiel")
    try:
        with tempfile.TemporaryDirectory(prefix="hub-sauvegarde-") as tmp, \
                zipfile.ZipFile(partiel, "w", zipfile.ZIP_DEFLATED, compresslevel=5, strict_timestamps=False) as z:
            def ajouter(f, nom):
                try:
                    z.write(f, nom)
                except (PermissionError, FileNotFoundError) as e:      # fichier efface ou tenu par un programme
                    avis.append(f"{nom} : {e.strerror}")

            def ajouter_dossier(base, nom, **kw):
                if base.is_dir():
                    for f in fichiers(base, **kw):
                        ajouter(f, f"{nom}/{f.relative_to(base).as_posix()}")

            z.writestr("RESTAURER.txt", RESTAURER)
            # 1. programme : fichiers actuels (meme pas encore commites) et historique
            suivis = git(racine, "ls-files", "-c", "-o", "--exclude-standard", "-z") if (racine / ".git").exists() else None
            if suivis is not None:
                for n in sorted({x for x in suivis.decode("utf-8").split("\0") if x}):
                    if (racine / n).is_file():
                        ajouter(racine / n, f"Programme/{n}")
                paquet = Path(tmp) / "historique.bundle"
                if git(racine, "bundle", "create", str(paquet), "--all") is not None and paquet.exists():
                    ajouter(paquet, "historique.bundle")
                else:
                    avis.append("historique git non copié")
            else:
                for n in PROGRAMME:
                    ajouter_dossier(racine / n, f"Programme/{n}", sauf_dossiers=("resultats", "sortie"), garder=lambda f: f.suffix != ".log")
                avis.append("pas d'historique git sur ce PC : fichiers du programme seulement")
            ajouter_dossier(racine / "Labo LLM" / "banc_agent" / "resultats", "Programme/Labo LLM/banc_agent/resultats",
                            garder=lambda f: f.suffix in (".md", ".json") and f.stat().st_size < 5_000_000)
            # 2. discussions Qwen et reglages du hub
            if config.is_dir():
                for f in fichiers(config, sauf_dossiers=("cache-conversations", "plugins", "shell-snapshots", "session-env", "sessions", "state")):
                    rel = f.relative_to(config)
                    if rel.parts[0] == "projects":
                        if len(rel.parts) > 1 and est_essai(rel.parts[1]):
                            continue
                        conversations += len(rel.parts) == 3 and f.suffix == ".jsonl"
                    ajouter(f, f"Discussions Qwen/{rel.as_posix()}")
            else:
                avis.append("dossier des discussions introuvable")
            # 3. Labo : copie coherente de la base, meme ouverte par le Labo
            labo = donnees / "LaboLLM"
            if (labo / "labo.db").exists():
                copie = Path(tmp) / "labo.db"
                with contextlib.closing(sqlite3.connect(f"{(labo / 'labo.db').as_uri()}?mode=ro", uri=True, timeout=30)) as src, \
                        contextlib.closing(sqlite3.connect(copie)) as dst:
                    src.backup(dst)
                    if dst.execute("pragma integrity_check").fetchone()[0] != "ok":
                        raise RuntimeError("la base du Labo est abîmée")
                    dst.execute("pragma journal_mode=delete")
                ajouter(copie, "Données/LaboLLM/labo.db")
            if (labo / "reglages.json").exists():
                z.writestr("Données/LaboLLM/reglages.json", sans_secrets(labo / "reglages.json"))
            ajouter_dossier(labo, "Données/LaboLLM", sauf_dossiers=("fenetre", "journaux", "vue-hub"),
                            garder=lambda f: not f.name.startswith("labo.db") and f.name not in ("reglages.json", "arret-hub.txt")
                            and f.suffix in (".json", ".md", ".txt", ".jsonl", ".csv", ".py", ".html"))
            # 4. agents, Atelier (sans ses copies de projets ni ses outils), materiel, modeles
            ajouter_dossier(donnees / "MiniAgents", "Données/MiniAgents", sauf_dossiers=("etat",), garder=lambda f: f.suffix != ".lock")
            ajouter_dossier(donnees / "AtelierAgent", "Données/AtelierAgent", sauf_dossiers=("Worktrees", "Tools"))
            for n in ("machine.json", "GodotLocalAI/capacites.json"):
                if (donnees / n).exists():
                    ajouter(donnees / n, f"Données/{n}")
            liste = modeles(donnees / "GodotLocalAI" / "HuggingFace")
            z.writestr("modeles.json", json.dumps(liste, ensure_ascii=False, indent=1))
            n = len(z.namelist())
        essai = essayer(partiel, n)
        if essai:
            avis.append(essai)
        os.replace(partiel, cible)
    except BaseException:
        with contextlib.suppress(OSError):
            partiel.unlink()
        raise
    if auto:
        for f in sorted(p for p in destination.iterdir() if AUTO.match(p.name))[:-garder]:
            with contextlib.suppress(OSError):
                f.unlink()
    return {"ok": True, "restauree": not essai, "fichier": str(cible), "octets": cible.stat().st_size, "fichiers": n, "conversations": conversations,
            "modeles": len(liste), "avis": avis, "date": datetime.datetime.now().isoformat(timespec="seconds"),
            "meme_disque": os.path.splitdrive(cible.resolve())[0].lower() == os.path.splitdrive(racine.resolve())[0].lower(),
            "libre": shutil.disk_usage(destination).free}


def main():
    a = argparse.ArgumentParser(description="Sauvegarde du HUB IA")
    a.add_argument("--destination", required=True)
    a.add_argument("--racine", default=str(Path(__file__).resolve().parent.parent))
    a.add_argument("--config", default=str(Path.home() / ".claude-qwen"))
    a.add_argument("--sortie", default="", help="resultat en JSON (lu par le hub)")
    a.add_argument("--auto", action="store_true", help="sauvegarde de la semaine : les 8 dernieres sont gardees")
    a = a.parse_args()
    try:
        r = sauvegarder(a.racine, a.config, a.destination, a.auto)
    except Exception as e:
        r = {"ok": False, "erreur": str(e) or type(e).__name__}
    if a.sortie:
        Path(a.sortie).write_text(json.dumps(r, ensure_ascii=False), encoding="utf-8")
    if sys.stdout:
        sys.stdout.reconfigure(encoding="utf-8")
        print(json.dumps(r, ensure_ascii=False, indent=1))
    return 0 if r["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
