"""Conversion de sous-titres SRT en WebVTT (pour le lecteur web de VIDEOTHEQUE). Voir SPEC.md."""
import argparse
import re
import sys

TEMPS = re.compile(r"^\s*(\d{1,2}):(\d{2}):(\d{2})(?:[,.](\d{1,3}))?\s*-->\s*(\d{1,2}):(\d{2}):(\d{2})(?:[,.](\d{1,3}))?(?:\s.*)?$")
GARDEES = re.compile(r"<(/?)([ibu])>", re.I)
BALISE = re.compile(r"</?[A-Za-z][^<>]*>")
ASS = re.compile(r"\{\\[^{}]*\}")
HAUT = re.compile(r"\{\\an[789]\}")


def decoder(octets):
    if octets.startswith(b"\xef\xbb\xbf"):
        return octets[3:].decode("utf-8", "replace")
    if octets.startswith(b"\xff\xfe"):
        return octets[2:].decode("utf-16-le", "replace")
    if octets.startswith(b"\xfe\xff"):
        return octets[2:].decode("utf-16-be", "replace")
    try:
        return octets.decode("utf-8")
    except UnicodeDecodeError:
        return octets.decode("cp1252", "replace")


def _ms(h, m, s, f):
    return ((int(h) * 60 + int(m)) * 60 + int(s)) * 1000 + (int(f.ljust(3, "0")) if f else 0)


def _fmt(ms):
    h, ms = divmod(ms, 3600000)
    m, ms = divmod(ms, 60000)
    s, ms = divmod(ms, 1000)
    return "%02d:%02d:%02d.%03d" % (h, m, s, ms)


def _echapper(texte):
    morceaux = []
    pos = 0
    for m in GARDEES.finditer(texte):
        morceaux.append(texte[pos:m.start()].replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"))
        morceaux.append("<%s%s>" % (m[1], m[2].lower()))
        pos = m.end()
    morceaux.append(texte[pos:].replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"))
    return "".join(morceaux)


def _nettoyer(ligne):
    ligne = ASS.sub("", ligne)
    ligne = BALISE.sub(lambda m: m[0] if GARDEES.fullmatch(m[0]) else "", ligne)
    return _echapper(ligne).strip()


def convertir(octets, decalage_ms=0):
    """Convertit le contenu d'un fichier SRT (bytes) en texte WebVTT. Renvoie (vtt, avertissements)."""
    texte = decoder(octets).replace("\r\n", "\n").replace("\r", "\n")
    blocs, courant = [], []
    for ligne in texte.split("\n"):
        if ligne.strip():
            courant.append(ligne.strip())
        elif courant:
            blocs.append(courant)
            courant = []
    if courant:
        blocs.append(courant)
    cues, avert = [], []
    for n, bloc in enumerate(blocs, 1):
        i = next((k for k, l in enumerate(bloc[:3]) if "-->" in l), None)
        m = TEMPS.match(bloc[i]) if i is not None else None
        if not m:
            avert.append("cue %d : temps illisible" % n)
            continue
        debut, fin = _ms(*m.group(1, 2, 3, 4)), _ms(*m.group(5, 6, 7, 8))
        if fin <= debut:
            avert.append("cue %d : fin avant le debut" % n)
            continue
        brut = bloc[i + 1:]
        haut = any(HAUT.search(l) for l in brut)
        lignes = [l for l in (_nettoyer(l) for l in brut) if l]
        if not lignes:
            avert.append("cue %d : texte vide" % n)
            continue
        debut, fin = debut + decalage_ms, fin + decalage_ms
        if fin <= 0:
            continue
        cues.append((max(0, debut), fin, haut, lignes))
    cues.sort(key=lambda c: c[0])
    if not cues:
        return "WEBVTT\n", avert
    sortie = ["WEBVTT", ""]
    for debut, fin, haut, lignes in cues:
        sortie.append("%s --> %s%s" % (_fmt(debut), _fmt(fin), " line:0" if haut else ""))
        sortie.extend(lignes)
        sortie.append("")
    return "\n".join(sortie), avert


def main(argv=None):
    ap = argparse.ArgumentParser(description="SRT -> WebVTT")
    ap.add_argument("entree")
    ap.add_argument("sortie")
    ap.add_argument("--decalage", type=int, default=0)
    a = ap.parse_args(argv)
    try:
        with open(a.entree, "rb") as f:
            octets = f.read()
    except OSError as e:
        print("Impossible de lire %s : %s" % (a.entree, e.strerror), file=sys.stderr)
        return 1
    vtt, avert = convertir(octets, a.decalage)
    for x in avert:
        print(x, file=sys.stderr)
    with open(a.sortie, "w", encoding="utf-8", newline="\n") as f:
        f.write(vtt)
    return 0


if __name__ == "__main__":
    sys.exit(main())
