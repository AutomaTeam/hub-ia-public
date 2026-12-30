"""Banc de relecture : bugs trouvés, fausses alertes, durée, sur de petits projets aux bugs connus.

  python "Labo LLM/banc_relecture/banc.py" fond                 l'agent de fond (son propre moteur, processeur seul)
  python "Labo LLM/banc_relecture/banc.py" qwen --port 8080     le relecteur, en une question, sans outils (un moteur doit répondre à ce port)
  --sans-contexte   sans les définitions et les appels joints à chaque lot, pour comparer
  --projets a,b     seulement ceux-là        --passages 2     plusieurs fois

Rien n'est envoyé hors du PC, aucun moteur n'est arrêté sauf celui que le banc a lancé.
"""
import argparse
import json
import re
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

ICI = Path(__file__).resolve().parent
sys.path[:0] = [str(ICI), str(ICI.parents[1] / "Qwen pour Claude/code-mode")]
from projets import PROJETS, construire


def noter(constats, bugs):
    """(bugs trouvés, dont affirmés, fausses alertes). « Affirmé » : le relecteur s'en dit sûr, au lieu de « à vérifier ».
    Un constat en trop sur un bug déjà trouvé n'est pas une fausse alerte."""
    trouves, surs, faux = set(), set(), 0
    for k in constats:
        texte = " ".join(str(k.get(c) or "") for c in ("titre", "probleme", "correction"))
        vus = {i for i, (fichiers, motif) in enumerate(bugs)
               if str(k.get("fichier", "")).replace("\\", "/") in fichiers and re.search(motif, texte, re.I | re.S)}
        trouves |= vus
        if k.get("sur", True):
            surs |= vus
        faux += not vus and bool(k.get("sur", True))
    return len(trouves), len(surs), faux


def lire(texte):
    """Constats du dernier objet JSON de la réponse."""
    for m in reversed(list(re.finditer(r"\{\s*\"constats\"", texte))):
        try:
            return json.JSONDecoder().raw_decode(texte[m.start():])[0]["constats"]
        except ValueError:
            continue
    raise ValueError("réponse sans constats")


def qwen(port, contexte):
    def relire(dossier, base, tete):
        r = subprocess.run(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(ICI / "plan.ps1"), "-Dossier", str(dossier), "-Base", base, "-Tete", tete],
                           capture_output=True, check=True, creationflags=subprocess.CREATE_NO_WINDOW)
        constats = []
        for lot in json.loads(r.stdout.decode("utf-8"))["lots"]:
            texte = lot["texte"] if contexte else lot["texte"].split("\n=== CONTEXTE : ")[0]
            corps = {"messages": [{"role": "user", "content": lot["consigne"] + "\n\nTu n'as aucun outil ici : réponds avec ce que tu vois.\n\n" + texte}], "temperature": 0.2, "max_tokens": 6000}
            q = urllib.request.Request(f"http://127.0.0.1:{port}/v1/chat/completions", json.dumps(corps).encode(), {"Content-Type": "application/json"})
            with urllib.request.urlopen(q, timeout=900) as rep:
                constats += lire(json.loads(rep.read())["choices"][0]["message"]["content"])
        return constats
    return relire, lambda: None


def fond():
    import renfort
    moteur = renfort.Engine()

    def relire(dossier, base, tete):
        moteur.start(None)
        return [dict(renfort.finding(p), sur=True) for p in renfort.inspect_version(moteur, dossier, tete, renfort.version_parts(dossier, tete, base))]
    return relire, moteur.stop


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    a = argparse.ArgumentParser()
    a.add_argument("qui", choices=["fond", "qwen"])
    a.add_argument("--port", type=int, default=8080)
    a.add_argument("--sans-contexte", action="store_true")
    a.add_argument("--projets", default=",".join(PROJETS))
    a.add_argument("--passages", type=int, default=1)
    a.add_argument("--sortie", help="fichier JSON des constats, pour les relire à la main")
    a = a.parse_args()
    relire, finir = fond() if a.qui == "fond" else qwen(a.port, not a.sans_contexte)
    total, tout = [0, 0, 0, 0, 0.0], []
    try:
        with tempfile.TemporaryDirectory(prefix="banc-relecture-", ignore_cleanup_errors=True) as tmp:
            tmp = Path(tmp).resolve()
            for passage in range(a.passages):
                for nom in a.projets.split(","):
                    dossier = tmp / f"{nom}-{passage}"
                    base, tete, bugs = construire(nom, dossier)
                    t = time.monotonic()
                    try:
                        constats = relire(dossier, base, tete)
                    except Exception as e:      # un essai raté compte comme zéro bug trouvé, jamais comme « rien à signaler »
                        print(f"{nom:14} ÉCHEC : {type(e).__name__} {e}", flush=True)
                        total[1] += len(bugs)
                        continue
                    duree = time.monotonic() - t
                    n, surs, faux = noter(constats, bugs)
                    print(f"{nom:14} {n}/{len(bugs)} bugs, {surs} affirmés   {faux} fausse(s) alerte(s)   {duree:5.0f} s", flush=True)
                    tout.append(dict(projet=nom, trouves=n, surs=surs, bugs=len(bugs), faux=faux, duree=round(duree), constats=constats))
                    total = [total[0] + n, total[1] + len(bugs), total[2] + surs, total[3] + faux, total[4] + duree]
    finally:
        finir()
    if a.sortie:
        Path(a.sortie).write_text(json.dumps(tout, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"TOTAL          {total[0]}/{total[1]} bugs, {total[2]} affirmés   {total[3]} fausse(s) alerte(s)   {total[4]:.0f} s")


if __name__ == "__main__":
    main()
