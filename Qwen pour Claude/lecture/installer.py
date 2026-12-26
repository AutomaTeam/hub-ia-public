"""Installe ce qu'il faut pour lire un type de fichiers, dans Données\\Lecture. Ne change rien dans Windows ni dans Python.

  python -I -B installer.py documents     PDF, Word, Excel, PowerPoint, images (~20 Mo)
  python -I -B installer.py voix          audio et vidéo : bibliothèques + modèle de transcription (~575 Mo)
  python -I -B installer.py archives      7-Zip, seulement si Windows ne sait pas ouvrir RAR et 7z (passe par winget)
  python -I -B installer.py --etat        composants présents, en JSON

Versions, adresses et empreintes SHA-256 sont figées dans exigences.json : un fichier différent est refusé.
Pas besoin de pip (le Python fourni par l'installateur du hub n'en a pas) : une roue est une archive zip.
Avancement : Données\\Lecture\\installation.json, relu par le hub.
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time
import urllib.request
import zipfile
from pathlib import Path

ICI = Path(__file__).resolve().parent
BASE = Path(os.environ.get("HUB_LECTURE") or ICI.parents[1] / "Données" / "Lecture")
LIB = BASE / "lib"
SANS_FENETRE = getattr(subprocess, "CREATE_NO_WINDOW", 0)
NOMS = {"documents": "Lecture des documents", "voix": "Lecture audio et vidéo", "archives": "7-Zip"}


def exigences():
    return json.loads((ICI / "exigences.json").read_text(encoding="utf-8"))


def roues(cle):
    liste = []
    for p in exigences()[cle]["paquets"]:
        r = next((r for r in p["roues"] if sys.version_info[1] in r["python"]), None)
        if not r or sys.version_info[0] != 3 or sys.maxsize < 2**32:
            raise RuntimeError(f"{p['nom']} n'existe pas pour Python {sys.version_info[0]}.{sys.version_info[1]}. "
                               "Installe Python 3.12 (64 bits) ou relance l'installateur du Hub IA.")
        liste.append(dict(r, nom=p["nom"], version=p["version"]))
    return liste


def sept_zip():
    for c in (shutil.which("7z"), *(Path(os.environ.get(v) or "C:/") / "7-Zip/7z.exe" for v in ("ProgramFiles", "ProgramW6432", "ProgramFiles(x86)"))):
        if c and Path(c).is_file():
            return str(c)
    return ""


def tar_windows():
    """tar.exe de Windows, seulement s'il lit RAR et 7z (libarchive 3.7 et plus : Windows 11 récent)."""
    exe = Path(os.environ.get("SystemRoot") or "C:/Windows") / "System32/tar.exe"
    try:
        t = subprocess.run([str(exe), "--version"], capture_output=True, timeout=10, creationflags=SANS_FENETRE).stdout.decode("ascii", "replace")
        v = t.split("libarchive ")[1].split()[0].split(".")
        return str(exe) if (int(v[0]), int(v[1])) >= (3, 7) and "liblzma" in t else ""
    except (OSError, IndexError, ValueError, subprocess.SubprocessError):
        return ""


def present(cle):
    if cle == "archives":
        return bool(sept_zip() or tar_windows())
    return (BASE / f"{cle}.json").is_file()      # écrit à la toute fin de l'installation (même test dans lecture.ps1)


def taille(cle):
    if cle == "archives":
        return 2_000_000
    try:
        return sum(r["taille"] for r in roues(cle)) + sum(f["taille"] for f in exigences()[cle].get("modele", {}).get("fichiers", []))
    except RuntimeError:
        return 0


def etat():
    return {c: {"nom": NOMS[c], "present": present(c), "taille": taille(c)} for c in NOMS}


class Avance:
    def __init__(self, cle):
        self.cle, self.total, self.fait, self.vu = cle, 0, 0, 0

    def dire(self, texte, fini=False, erreur="", force=True):
        if not force and time.time() - self.vu < 0.5:
            return
        self.vu = time.time()
        d = {"composant": self.cle, "pid": os.getpid(), "texte": texte, "fini": fini, "erreur": erreur,
             "pourcent": 100 if fini and not erreur else int(100 * self.fait / self.total) if self.total else 0}
        t = BASE / "installation.tmp"
        t.write_text(json.dumps(d, ensure_ascii=False), encoding="utf-8")
        for _ in range(20):                     # le hub peut être en train de le lire
            try:
                t.replace(BASE / "installation.json")
                break
            except PermissionError:
                time.sleep(0.05)


def telecharger(url, dest, sha, octets, avance, texte):
    """Reprend un téléchargement interrompu, puis vérifie la taille et l'empreinte."""
    if not url.startswith(("https://files.pythonhosted.org/", "https://huggingface.co/")):
        raise RuntimeError("Adresse de téléchargement non reconnue.")
    part = dest.with_name(dest.name + ".part")
    depart = avance.fait
    for essai in range(4):
        deja = part.stat().st_size if part.exists() else 0
        if deja >= octets:
            break
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "hub-ia-lecture", **({"Range": f"bytes={deja}-"} if deja else {})})
            with urllib.request.urlopen(req, timeout=60) as r, open(part, "ab" if deja and r.status == 206 else "wb") as f:
                fait = f.tell()
                while bloc := r.read(1 << 20):
                    f.write(bloc)
                    fait += len(bloc)
                    avance.fait = depart + fait
                    avance.dire(texte, force=False)
        except OSError:
            if essai == 3:
                raise RuntimeError("Téléchargement interrompu. Vérifie la connexion, puis réessaie : il reprendra où il s'est arrêté.") from None
            time.sleep(2 * (essai + 1))
    h = hashlib.sha256()
    with open(part, "rb") as f:
        while bloc := f.read(1 << 20):
            h.update(bloc)
    if part.stat().st_size != octets or (sha and h.hexdigest() != sha):
        part.unlink()
        raise RuntimeError(f"Fichier reçu différent de celui attendu ({dest.name}) : supprimé. Réessaie.")
    part.replace(dest)
    avance.fait = depart + octets


def poser_roue(archive, dossier):
    """Une roue : ses fichiers vont dans dossier ; {nom}.data/purelib et platlib y sont fusionnés, le reste est ignoré."""
    racine = dossier.resolve()
    with zipfile.ZipFile(archive) as z:
        for m in z.infolist():
            nom = m.filename
            if m.is_dir():
                continue
            tete, _, suite = nom.partition("/")
            if tete.endswith(".data"):
                genre, _, nom = suite.partition("/")
                if genre not in ("purelib", "platlib"):
                    continue
            cible = (racine / nom).resolve()
            if not cible.is_relative_to(racine):
                raise RuntimeError("Archive refusée : chemin anormal.")
            cible.parent.mkdir(parents=True, exist_ok=True)
            cible.write_bytes(z.read(m))


def installer(cle):
    BASE.mkdir(parents=True, exist_ok=True)
    a = Avance(cle)
    a.dire("Préparation…")
    if cle == "archives":
        return installer_archives(a)
    cles = [c for c in ("documents", "voix") if (c == cle or (cle == "voix" and c == "documents")) and not present(c)]
    lots = {c: roues(c) for c in cles}
    modeles = [f for c in cles for f in exigences()[c].get("modele", {}).get("fichiers", [])]
    a.total = sum(r["taille"] for l in lots.values() for r in l) + sum(f["taille"] for f in modeles)
    if shutil.disk_usage(BASE).free < a.total * 3 + 200_000_000:
        raise RuntimeError(f"Place insuffisante : il faut environ {a.total * 3 / 1e9 + 0.2:.1f} Go libres.")
    tel = BASE / "telechargements"
    tel.mkdir(exist_ok=True)
    for c, liste in lots.items():
        for r in liste:
            f = tel / r["url"].rsplit("/", 1)[1]
            telecharger(r["url"], f, r["sha256"], r["taille"], a, f"Téléchargement de {r['nom']}")
            LIB.mkdir(exist_ok=True)
            poser_roue(f, LIB)
            f.unlink()
        m = exigences()[c].get("modele")
        if m:
            d = BASE / "modele"
            d.mkdir(exist_ok=True)
            for x in m["fichiers"]:
                if not (d / x["nom"]).is_file() or (d / x["nom"]).stat().st_size != x["taille"]:
                    telecharger(x["url"], d / x["nom"], x.get("sha256", ""), x["taille"], a, "Téléchargement du modèle de transcription")
                else:
                    a.fait += x["taille"]
        a.dire("Vérification…")
        verifier(c)
        (BASE / f"{c}.json").write_text(json.dumps({"python": list(sys.version_info[:3]), "paquets": [f"{r['nom']} {r['version']}" for r in liste]}), encoding="utf-8")
    a.dire(f"{NOMS[cle]} : installé.", fini=True)


def verifier(cle):
    essai = {"documents": "import pypdf, pypdfium2, openpyxl, xlrd, olefile, docx, pptx, reportlab, PIL.Image",
             "voix": "import lecture; lecture.charger_whisper()"}[cle]
    r = subprocess.run([sys.executable, "-I", "-B", "-c", f"import sys; sys.path[:0] = [{str(ICI)!r}, {str(LIB)!r}]; {essai}"], capture_output=True, timeout=180,
                       creationflags=SANS_FENETRE, env=dict(os.environ, HUB_LECTURE=str(BASE)))
    if r.returncode:
        raise RuntimeError("Installé, mais ne démarre pas : " + (r.stderr.decode("utf-8", "replace").strip().splitlines() or ["raison inconnue"])[-1][:200])


def installer_archives(a):
    if not present("archives"):
        w = shutil.which("winget")
        if not w:
            raise RuntimeError("Windows ne propose pas winget sur ce PC. Installe 7-Zip depuis https://www.7-zip.org/")
        a.dire("Installation de 7-Zip : Windows peut demander ton accord.")
        r = subprocess.run([w, "install", "--id", "7zip.7zip", "-e", "--source", "winget", "--silent", "--accept-package-agreements",
                            "--accept-source-agreements", "--disable-interactivity"], capture_output=True, timeout=900, creationflags=SANS_FENETRE)
        if not sept_zip():
            raise RuntimeError(f"7-Zip n'a pas été installé (code {r.returncode & 0xFFFFFFFF:X}). Page officielle : https://www.7-zip.org/")
    a.dire("RAR et 7z : prêt.", fini=True)


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    cle = sys.argv[1] if len(sys.argv) == 2 else ""
    if cle == "--etat":
        print(json.dumps(etat(), ensure_ascii=False))
    elif cle in NOMS:
        try:
            installer(cle)
            print("ok")
        except Exception as e:
            t = str(e)[:400] if isinstance(e, RuntimeError) else f"Installation impossible ({type(e).__name__} : {str(e)[:200]})."
            BASE.mkdir(parents=True, exist_ok=True)
            Avance(cle).dire(t, fini=True, erreur=t)
            print(t)
            sys.exit(1)
    else:
        print(__doc__)
        sys.exit(2)
