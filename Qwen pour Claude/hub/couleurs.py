"""Porte les couleurs communes (couleurs.json) vers les pages web : Labo et téléphone, connexion, voix.

La fenêtre du Hub lit couleurs.json à l'ouverture (#Menthe) ; les pages utilisent var(--c-menthe).
Après un changement dans couleurs.json : python couleurs.py       (--verifier : dit seulement ce qui n'est pas à jour)
"""
import json
import re
import sys
from pathlib import Path

ICI = Path(__file__).resolve().parent
RACINE = ICI.parent.parent
UI = RACINE / "Labo LLM" / "ui"
# pages isolées : elles ne peuvent pas charger couleurs.css, les couleurs sont recopiées entre deux repères
ISOLEES = [ICI.parent / "voix" / "voix.html", RACINE / "Labo LLM" / "labo" / "distant.py"]
BLOC = re.compile(r"/\*couleurs\*/.*?/\*fin couleurs\*/", re.S)
BARRE = re.compile(r'(<meta name="theme-color" content=")#[0-9A-Fa-f]{6}(")')


def couleurs():
    return json.loads((ICI / "couleurs.json").read_text(encoding="utf-8"))


def variable(nom):
    """MentheFond -> --c-menthe-fond"""
    return "--c-" + re.sub(r"(?<!^)([A-Z])", r"-\1", nom).lower()


def feuille(c):
    lignes = [f"  {variable(n)}: {h}; {variable(n)}-rgb: {','.join(str(int(h[i:i + 2], 16)) for i in (1, 3, 5))};" for n, h in c.items()]
    return "/* Fabriqué par « Qwen pour Claude/hub/couleurs.py » depuis couleurs.json : ne pas modifier ici. */\n:root {\n" + "\n".join(lignes) + "\n}\n"


def attendus():
    """Contenu voulu de chaque fichier."""
    c = couleurs()
    r = {UI / "couleurs.css": feuille(c)}
    for f in ISOLEES:
        t = f.read_text(encoding="utf-8")
        reste = BLOC.sub("", t)
        utiles = [n for n in c if f"var({variable(n)})" in reste]
        bloc = "/*couleurs*/:root{" + ";".join(f"{variable(n)}:{c[n]}" for n in utiles) + "}/*fin couleurs*/"
        r[f] = BLOC.sub(lambda _: bloc, t)
    f = UI / "index.html"
    r[f] = f.read_text(encoding="utf-8")
    for f in (UI / "index.html", ISOLEES[1]):
        r[f] = BARRE.sub(lambda m: m[1] + c["Fond"] + m[2], r[f])
    return r


def main():
    ecart = []
    for f, voulu in attendus().items():
        actuel = f.read_text(encoding="utf-8") if f.exists() else ""
        if actuel == voulu:
            continue
        ecart.append(f.name)
        if "--verifier" not in sys.argv:
            crlf = f.exists() and b"\r\n" in f.read_bytes()
            f.write_bytes((voulu.replace("\n", "\r\n") if crlf else voulu).encode("utf-8"))
    print("À jour." if not ecart else ("Pas à jour : " if "--verifier" in sys.argv else "Mis à jour : ") + ", ".join(ecart))
    return 1 if ecart and "--verifier" in sys.argv else 0


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.exit(main())
