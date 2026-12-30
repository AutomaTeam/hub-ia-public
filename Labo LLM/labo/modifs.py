"""Modifications des fichiers, vues du téléphone : le panneau « Modifications » du hub (hub/modifications.ps1), même moteur.

Une photo du dossier avant chaque réponse, une comparaison après. Le moteur (hub/suivi.cs) tourne dans un petit PowerShell,
suivi-pont.ps1. Les copies (Données/Suivi) et la liste des versions d'une discussion sont celles du hub : une discussion
commencée ici se retrouve sur le PC avec ses versions, et l'inverse.
"""
import base64
import html
import json
import mimetypes
import os
import re
import shutil
import subprocess
import sys
import threading
import time
from concurrent.futures import Future, ThreadPoolExecutor
from pathlib import Path
from urllib.parse import unquote

from . import config

RELAIS = config.HUB_DIR / "Qwen pour Claude" / "suivi-pont.ps1"
LECTEUR = config.HUB_DIR / "Qwen pour Claude" / "lecture" / "lecture.py"
MAGASINS = config.HUB_DIR / "Données" / "Suivi"
NO_WINDOW = 0x08000000
ECRITURES = ("Write", "Edit", "MultiEdit", "NotebookEdit")
MAX_PAGE = 12 * 1024 ** 2
MAX_APERCU = 1500             # lignes envoyées au téléphone avec une demande d'accord


def git():
    endroit = config.HUB_DIR / "Données" / "Git" / "cmd" / "git.exe"
    return shutil.which("git") or (str(endroit) if endroit.exists() else None)


def titre(fichiers, en_plus=0):
    n, etats = len(fichiers) + en_plus, {f["Etat"] for f in fichiers}
    s = "s" if n > 1 else ""
    mots = {"A": f"créé{s}", "M": f"modifié{s}", "D": f"supprimé{s}", "R": f"renommé{s} ou déplacé{s}"}
    return f"{n} fichier{s} " + (mots[etats.pop()] if len(etats) == 1 else f"changé{s}")


def liste(x):
    """PowerShell écrit parfois une liste d'un seul élément sans ses crochets."""
    return x if isinstance(x, list) else [x] if x else []


def lire_tours(session):
    if not re.fullmatch(r"[A-Za-z0-9-]{4,80}", session or ""):
        return []
    try:
        d = json.loads((MAGASINS / "tours" / f"{session}.json").read_text(encoding="utf-8-sig"))
        return [{**t, "message": str(t.get("message") or ""), "noms": liste(t.get("noms")), "hors": liste(t.get("hors"))}
                for t in liste(d.get("tours")) if t.get("avant") and t.get("apres")]
    except (OSError, ValueError, AttributeError):
        return []


def placer(elements, tours):
    """Historique d'une discussion : chaque carte reprend sa place, sous la réponse qui suit le message."""
    el, fin = list(elements), len(elements)
    for i in reversed(range(len(tours))):
        m = tours[i]["message"].strip()
        k = next((k for k in reversed(range(fin)) if m and el[k][0] == "user" and (el[k][1].strip().startswith(m) or el[k][1].strip().endswith(m))), None)
        if k is not None:
            suivant = next((j for j in range(k + 1, fin) if el[j][0] == "user"), fin)
            el.insert(suivant, ("modifs", i))
            fin = k
    return el


def en_lignes(lignes):
    return [[l["Genre"], l["NumAvant"], l["NumApres"], l["Debut"], l["Milieu"] or "", l["Fin"] or ""] for l in lignes or []]


def carte(tour, i):
    return {"tour": i, "nb": tour["nb"], "plus": tour["plus"], "moins": tour["moins"], "titre": tour["titre"], "noms": tour["noms"],
            "hors": tour["hors"], "tot": bool(tour.get("tot"))}


class Suivi:
    """Les versions d'une discussion. Tout passe à la suite, dans un seul fil : la réponse de Qwen n'attend jamais."""

    def __init__(self, dossier, session, log):
        self.dossier, self.session, self.log = dossier, session or "", log
        self.tours = lire_tours(session)
        self.derniere = self.tours[-1]["apres"] if self.tours else ""
        self.tour, self.refus, self.annonce, self.remis = None, "", False, {}
        self.proc = None
        self.fil = ThreadPoolExecutor(1, "modifications")
        self.fil.submit(self._ouvrir)

    # ---------- relais ----------
    def _demander(self, op, **kw):
        if not self.proc:
            raise RuntimeError(self.refus or "Suivi des modifications indisponible.")
        self.proc.stdin.write(json.dumps({"op": op, **{k: v for k, v in kw.items() if v is not None}}) + "\n")
        self.proc.stdin.flush()
        l = self.proc.stdout.readline()
        if not l:
            raise RuntimeError("Le suivi des modifications s'est arrêté.")
        r = json.loads(l)
        if r.get("erreur"):
            raise RuntimeError(r["erreur"])
        return r

    def _ouvrir(self):
        try:
            g = git()
            if not g or not RELAIS.exists():
                raise RuntimeError("Git est absent de ce PC.")
            self.proc = subprocess.Popen(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(RELAIS)], stdin=subprocess.PIPE,
                                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, creationflags=NO_WINDOW, encoding="utf-8")
            python = Path(sys.executable).with_name("python.exe")
            vu = self._demander("ouvrir", dossier=self.dossier, magasins=str(MAGASINS), git=g, python=str(python if python.exists() else sys.executable),
                                lecteur=str(LECTEUR))["vu"]
            if not vu:
                self._demander("photo")     # projet jamais vu : la première photo est la plus longue, autant la commencer tout de suite
        except Exception as e:
            self._refuser(e)

    def _refuser(self, e):
        if not self.refus:
            self.refus = str(e)
            self.log(f"Modifications de fichiers non suivies pour {Path(self.dossier).name} : {e}")

    # ---------- une réponse de Qwen = une version ----------
    def debut(self, message):
        """Avant la réponse. message=None : Qwen reprend seul (commande en arrière-plan), on repart de l'état précédent."""
        if self.tour:
            return
        if self.refus or (message is None and self.derniere):
            avant = Future()
            avant.set_result(self.derniere)
        else:
            avant = self.fil.submit(lambda: self._demander("photo")["photo"])
        self.remis = {}
        self.tour = {"avant": avant, "heure": time.strftime("%Y-%m-%dT%H:%M:%S"), "message": message or "", "hors": [], "tot": False}

    def ecrit(self, chemin):
        """Qwen vient d'écrire ce fichier. Hors du dossier : signalé, sans avant / après."""
        t = self.tour
        if not t or not chemin or not os.path.isabs(chemin):
            return
        chemin, base = os.path.abspath(chemin), os.path.abspath(self.dossier).rstrip("\\") + "\\"
        if not chemin.lower().startswith(base.lower()):
            if chemin not in t["hors"]:
                t["hors"].append(chemin)
        elif not t["avant"].done():
            t["tot"] = True         # première photo pas finie : ce changement-là peut manquer

    def fin(self, session, montrer):
        """Après la réponse. montrer(**carte) est appelé plus tard, s'il y a quelque chose à voir."""
        t, self.tour = self.tour, None
        if t:
            self.session = session or self.session
            self.fil.submit(self._finir, t, montrer)

    def _finir(self, t, montrer):
        try:
            if self.refus:
                raise RuntimeError(self.refus)
            c = self._demander("comparer", avant=t["avant"].result())["comparaison"]
        except Exception as e:
            self._refuser(e)
            if not self.annonce:
                self.annonce = True         # dit une fois par discussion
                montrer(refus=self.refus)
            return
        self.derniere = c["Apres"]
        f = c["Fichiers"]
        t = {"avant": c["Avant"], "apres": c["Apres"], "heure": t["heure"], "message": t["message"], "nb": len(f) + c["EnPlus"], "plus": c["Plus"],
             "moins": c["Moins"], "titre": titre(f, c["EnPlus"]) if f else "", "hors": t["hors"], "tot": t["tot"],
             "noms": [{"chemin": x["Chemin"], "nom": x["Nom"], "libelle": x["Libelle"], "plus": x["Plus"], "moins": x["Moins"]} for x in f[:5]]}
        if f:
            self.tours.append(t)
            self._garder()
        if f or t["hors"] or t["tot"]:
            montrer(**carte(t, len(self.tours) - 1 if f else None))

    def _garder(self):
        if re.fullmatch(r"[A-Za-z0-9-]{4,80}", self.session):
            d = MAGASINS / "tours"
            d.mkdir(parents=True, exist_ok=True)
            tours = [{k: v for k, v in t.items() if k != "tot"} for t in self.tours]
            config.ecrire_atomique(d / f"{self.session}.json", json.dumps({"dossier": self.dossier, "tours": tours}, ensure_ascii=False))

    def fermer(self, session=""):
        """Discussion fermée : la version en cours est gardée, puis le relais s'arrête. Ne fait pas attendre."""
        self.fin(session, lambda **_: None)
        self.fil.submit(self._arreter)
        self.fil.shutdown(wait=False)

    def _arreter(self):
        p, self.proc = self.proc, None
        if p:
            p.stdin.close()
            p.stdout.close()
            try:
                p.wait(5)
            except subprocess.TimeoutExpired:
                p.kill()

    # ---------- avant l'accord ----------
    def proposer(self, outil, entree, montrer):
        """Ce que Qwen veut changer, calculé en fond d'après le fichier actuel : rien n'est écrit. False : rien à montrer pour cet outil."""
        e = entree if isinstance(entree, dict) else {}
        chemin = str(e.get("file_path") or "")
        if self.refus or not chemin or outil not in ("Write", "Edit", "MultiEdit"):
            return False
        m = [x for x in (e.get("edits") or [] if outil == "MultiEdit" else [e] if outil == "Edit" else []) if isinstance(x, dict)]

        def calculer():
            try:
                p = self._demander("proposer", chemin=os.path.join(self.dossier, chemin), ecrire="1" if outil == "Write" else "0", contenu=str(e.get("content") or ""),
                                   avants=json.dumps([str(x.get("old_string") or "") for x in m]), apres=json.dumps([str(x.get("new_string") or "") for x in m]),
                                   tout=json.dumps([bool(x.get("replace_all")) for x in m]))["proposition"]
                lignes = en_lignes(p["Lignes"])
                montrer({"nouveau": p["Nouveau"], "plus": p["Plus"], "moins": p["Moins"], "message": p["Message"] or "", "total": len(lignes), "lignes": lignes[:MAX_APERCU]})
            except Exception as x:
                self.log(f"Aperçu avant accord impossible : {x}")
                montrer({"message": "Aperçu impossible : regarde la demande sur le PC avant d'autoriser.", "total": 0, "lignes": []})
        self.fil.submit(calculer)
        return True

    # ---------- demandes du panneau ----------
    def _photos(self, i):
        """Version i ; -1 : tout depuis le début de la discussion."""
        t = self.tours
        if not t or not -1 <= i < len(t):
            raise ValueError("Cette version n'est plus disponible.")
        return {"avant": t[max(i, 0)]["avant"], "apres": t[i]["apres"]}

    def _suite(self, *a, **kw):
        if self.refus:
            raise RuntimeError(self.refus)
        return self.fil.submit(self._demander, *a, **kw).result(120)

    def version(self, i):
        p = self._photos(i)
        c = self._suite("comparer", **p)["comparaison"]
        t = self.tours[i]
        return {"tour": i, "total": len(self.tours), "message": "" if i < 0 else t["message"], "heure": t["heure"], "titre": "" if i < 0 else t["titre"],
                "enPlus": c["EnPlus"], "fichiers": [{**{k.lower(): x[k] for k in ("Chemin", "Nom", "Etat", "Libelle", "Detail", "Plus", "Moins", "Lourd")},
                                                     "remis": f"{p['avant']}>{x['Chemin']}" in self.remis} for x in c["Fichiers"]]}

    def voir(self, i, chemin):
        return self._suite("voir", chemin=chemin, **self._photos(i))["vue"]

    def annuler(self, i, chemin, retablir):
        """Remet un fichier comme avant cette version, ou rétablit ce qui vient d'être annulé."""
        p = self._photos(i)
        cle = f"{p['avant']}>{chemin}"
        if retablir != (cle in self.remis):
            raise ValueError("C'est déjà fait : rouvre le panneau.")
        photo = self._suite("etablir", chemin=chemin, photo=self.remis[cle] if retablir else p["avant"], **p)["photo"]
        if retablir:
            del self.remis[cle]
        else:
            self.remis[cle] = photo
        self.derniere = ""          # le dossier vient de changer sans Qwen

    def note(self):
        """Qwen ne voit pas un retour en arrière : on le prévient au prochain message."""
        noms = sorted({k.split(">")[-1] for k in self.remis})
        return f"<hub-note>L'utilisateur a annulé tes changements dans : {', '.join(noms)}. Relis ces fichiers avant de les modifier.</hub-note>" if noms else ""

    def page(self, i, chemin):
        """La page telle qu'elle est maintenant, pour l'aperçu."""
        if not any(f["chemin"] == chemin and f["etat"] != "D" for f in self.version(i)["fichiers"]):
            raise ValueError("Cette page n'est pas dans cette version.")
        return page(Path(self.dossier), chemin)


# ---------- aperçu d'une page ----------
SCRIPT_LIENS = ("<script>addEventListener('click',e=>{const a=e.target.closest&&e.target.closest('a[href]');if(!a)return;e.preventDefault();"
                "const l=a.getAttribute('href');if(l[0]==='#')(document.getElementById(decodeURIComponent(l.slice(1)))||document.body).scrollIntoView()})</script>")


def page(racine, chemin):
    """Le cadre de l'aperçu est isolé du Labo et ne peut donc pas demander les fichiers voisins : styles, scripts et images du
    projet sont mis dans la page. Rien n'est lu hors du dossier du projet."""
    racine = racine.resolve()
    reste = MAX_PAGE

    def voisin(lien, depuis):
        nonlocal reste
        lien = unquote(html.unescape(lien).strip()).split("#")[0].split("?")[0]
        if not lien or re.match(r"[a-z][a-z0-9+.-]*:|//|\\\\", lien, re.I):
            return None
        try:
            p = ((racine if lien.startswith("/") else depuis) / lien.lstrip("/")).resolve()
            if not p.is_relative_to(racine) or not p.is_file() or p.stat().st_size > reste:
                return None
            reste -= p.stat().st_size
            octets = p.read_bytes()
        except (OSError, ValueError):
            return None
        genre = mimetypes.guess_type(p.name)[0] or "application/octet-stream"
        if p.suffix.lower() == ".css":
            octets = urls(octets.decode("utf-8", "replace"), p.parent).encode()
        elif p.suffix.lower() in (".js", ".mjs"):
            genre = "text/javascript"
        return f"data:{genre}{';charset=utf-8' if genre.startswith('text/') else ''};base64,{base64.b64encode(octets).decode()}"

    def urls(css, depuis):
        return re.sub(r"url\(\s*(['\"]?)([^'\")]+)\1\s*\)", lambda m: f"url({m[1]}{voisin(m[2], depuis) or m[2]}{m[1]})", css)

    f = (racine / chemin).resolve()
    if not f.is_relative_to(racine) or not f.is_file():
        raise ValueError("Cette page n'existe plus.")
    if f.stat().st_size > MAX_PAGE:
        raise ValueError("Page trop lourde pour l'aperçu.")
    t = f.read_text(encoding="utf-8-sig", errors="replace")
    t = re.sub(r"""(<(?:script|link|img|image|source|audio|video|input)\b[^>]*?\s(?:src|href|poster)\s*=\s*)(["'])(.*?)\2""",
               lambda m: f"{m[1]}{m[2]}{voisin(m[3], f.parent) or m[3]}{m[2]}", t, flags=re.I | re.S)
    t = re.sub(r"(<style\b[^>]*>)(.*?)(</style>)", lambda m: m[1] + urls(m[2], f.parent) + m[3], t, flags=re.I | re.S)
    return t if f.suffix.lower() == ".svg" else t + SCRIPT_LIENS
