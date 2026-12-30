"""Titre court d'une discussion, proposé par le petit modèle 3B sur le processeur (environ 5 s, priorité basse).

  python titres.py <discussion.jsonl> <sortie.json>     écrit {"titre": "..."} ; titre vide si rien ne convient
"""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import threading

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))
import mini_agents as mini

CONSIGNE = ("Tu donnes un titre à une demande. Réponds seulement par le titre, en français, de 3 à 6 mots, sans guillemets ni point final. "
            "Le titre nomme le sujet, pas la personne.")
EXEMPLES = ("Demande : corrige le bug quand je lance un épisode d'un pack de saison\nTitre : Bug de lancement des épisodes\n\n"
            "Demande : fais moi un site pour vendre mes vélos\nTitre : Site de vente de vélos\n\nDemande : ")
MOTS_MIN, LETTRES_MAX, MESSAGES_LUS = 3, 60, 6


def demandes(fichier):
    """Les premiers messages écrits par l'utilisateur, sans les blocs ajoutés par le Hub."""
    trouves = []
    with open(fichier, encoding="utf-8", errors="replace") as f:
        for ligne in f:
            if '"type":"user"' not in ligne or len(ligne) > 2_000_000:
                continue
            try:
                o = json.loads(ligne)
            except ValueError:
                continue
            if o.get("type") != "user" or o.get("isMeta") or o.get("isSidechain") or o.get("isCompactSummary"):
                continue
            c = (o.get("message") or {}).get("content")
            blocs = [c] if isinstance(c, str) else [b.get("text", "") for b in c or [] if isinstance(b, dict) and b.get("type") == "text"]
            texte = " ".join(" ".join(b.split()) for b in blocs if b.strip() and not b.lstrip().startswith("<"))
            if texte:
                trouves.append(texte)
            if len(trouves) >= MESSAGES_LUS:
                break
    return trouves


def choisir(messages):
    """« Salut » ne dit rien : la première demande d'au moins trois mots."""
    return next((m[:400] for m in messages if len(m.split()) >= MOTS_MIN), "")


def nettoyer(reponse):
    t = reponse.replace("[end of text]", "").strip().split("\n")[0]
    t = re.sub(r"^(titre|title)\s*:\s*", "", t.strip(), flags=re.I).rstrip(" .:;,").strip(" \"'«»“”*#`").rstrip(" .:;,")
    if not 2 <= len(t) <= LETTRES_MAX or len(t.split()) > 10 or "<|" in t:
        return ""
    return t[0].upper() + t[1:]


def titrer(fichier, annule=None):
    demande = choisir(demandes(fichier))
    if not demande or not mini.available():
        return ""
    with mini.slot(annule or threading.Event()), tempfile.TemporaryDirectory(prefix="HubTitre-") as d:
        texte = Path(d) / "demande.txt"
        texte.write_text(EXEMPLES + demande.replace("<|", "< |") + "\nTitre :", encoding="utf-8")
        cmd = mini.command("synthese", texte, 2)
        for option, valeur in (("-sys", CONSIGNE), ("-n", "24"), ("-c", "1024"), ("--temp", "0")):
            cmd[cmd.index(option) + 1] = valeur
        env = {**{k: os.environ[k] for k in ("SystemRoot", "WINDIR", "TEMP", "TMP") if k in os.environ}, "CUDA_VISIBLE_DEVICES": "-1", "OMP_NUM_THREADS": "2"}
        r = subprocess.run(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, cwd=mini.EXE.parent, env=env, timeout=60,
                           creationflags=subprocess.CREATE_NO_WINDOW | subprocess.BELOW_NORMAL_PRIORITY_CLASS)
    return nettoyer(r.stdout.decode("utf-8", "replace")) if r.returncode == 0 else ""


if __name__ == "__main__":
    titre = ""
    try:
        titre = titrer(sys.argv[1])
    except (OSError, ValueError, subprocess.SubprocessError):
        pass
    Path(sys.argv[2]).write_text(json.dumps({"titre": titre}, ensure_ascii=False), encoding="utf-8")
