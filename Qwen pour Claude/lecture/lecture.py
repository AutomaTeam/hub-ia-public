"""Lit n'importe quel fichier courant et en rend le texte (et des images pour un modèle qui voit). Lecture seule.

  python -I -B lecture.py <fichier> [ligne de départ] [caractères] [lignes] [images] [fichier dans l'archive]

Rend une ligne JSON : ok, texte, suite (prochaine ligne, ou null), images (JPEG en base64), manque (composant à installer).
Utilisé par le chat du hub (serveur.py), le téléphone et l'Atelier Agent. Rien n'est exécuté ni envoyé sur Internet.
Les composants sont dans Données\\Lecture (voir installer.py). Les longues lectures (OCR, transcription) sont gardées 30 jours.
"""
import base64
import contextlib
import hashlib
import html
import io
import json
import os
import re
import struct
import subprocess
import sys
import tarfile
import time
import types
import zipfile
from pathlib import Path
from xml.etree import ElementTree as ET

ICI = Path(__file__).resolve().parent
if str(ICI) not in sys.path:
    sys.path.insert(0, str(ICI))
import installer  # noqa: E402

BASE, LIB = installer.BASE, installer.LIB
SANS_FENETRE = installer.SANS_FENETRE
Mo = 1024 * 1024

IMAGES = {".png", ".jpg", ".jpeg", ".jfif", ".bmp", ".gif", ".tif", ".tiff", ".webp", ".ico"}
WORD, EXCEL, PPT = {".docx", ".docm", ".dotx"}, {".xlsx", ".xlsm", ".xltx"}, {".pptx", ".pptm", ".ppsx", ".potx"}
ODF = {".odt", ".ods", ".odp"}
ANCIENS = {".doc", ".dot", ".xls", ".xlt", ".ppt", ".pps", ".msg"}
AUDIO = {".mp3", ".wav", ".m4a", ".aac", ".flac", ".ogg", ".opus", ".wma", ".aiff"}
VIDEO = {".mp4", ".mkv", ".mov", ".avi", ".webm", ".wmv", ".m4v", ".mpg", ".mpeg", ".flv", ".3gp", ".ts", ".mts"}
ARCHIVES_7Z = {".rar", ".7z", ".cab", ".iso"}
ARCHIVES = {".zip", ".jar", ".cbz", ".tar", ".tgz", ".gz", ".bz2", ".xz", ".tbz2", ".txz"} | ARCHIVES_7Z
TRANCHE = 300                                   # secondes transcrites à la fois
MAX_DOC, MAX_EXTRAIT = 256 * Mo, 4096 * Mo


class Refus(ValueError):
    """Explication destinée à l'utilisateur."""


class Manque(Exception):
    def __init__(self, cle):
        super().__init__(cle)
        self.cle = cle


def exiger(cle):
    if not installer.present(cle):
        raise Manque(cle)
    if cle != "archives" and str(LIB) not in sys.path:
        sys.path.insert(1, str(LIB))


def octets(n):
    for u in ("octets", "Ko", "Mo", "Go"):
        if n < 1024 or u == "Go":
            return f"{n:.0f} {u}" if u in ("octets", "Ko") else f"{n:.1f} {u}".replace(".", ",")
        n /= 1024


def duree(s):
    s = int(s)
    return f"{s // 3600}:{s // 60 % 60:02}:{s % 60:02}" if s >= 3600 else f"{s // 60:02}:{s % 60:02}"


# ---------- résultats gardés ----------
def cle_fichier(f, plus=""):
    s = f.stat()
    return hashlib.sha256(f"{f}|{s.st_size}|{s.st_mtime_ns}|{plus}".encode("utf-8", "replace")).hexdigest()[:32]


def garder(f, etiquette, calcul):
    c = BASE / "cache" / f"{cle_fichier(f, etiquette)}.json"
    with contextlib.suppress(OSError, ValueError):
        return json.loads(c.read_text(encoding="utf-8"))
    v = calcul()
    c.parent.mkdir(parents=True, exist_ok=True)
    t = c.with_suffix(f".{os.getpid()}.tmp")
    t.write_text(json.dumps(v, ensure_ascii=False), encoding="utf-8")
    with contextlib.suppress(OSError):
        t.replace(c)
    return v


def menage():
    """Une fois par jour : enlève ce qui a été extrait, transcrit ou reçu du téléphone il y a plus de 30 jours."""
    m = BASE / "menage.txt"
    if not BASE.is_dir() or (m.exists() and time.time() - m.stat().st_mtime < 86400):
        return
    m.write_text("", encoding="utf-8")
    for d in ("cache", "extraits", "telephone"):
        for f in (BASE / d).glob("*"):
            with contextlib.suppress(OSError):
                if f.is_file() and time.time() - f.stat().st_mtime > 30 * 86400:
                    f.unlink()


# ---------- images et reconnaissance de texte ----------
def ouvrir_image(source):
    exiger("documents")
    from PIL import Image
    Image.MAX_IMAGE_PIXELS = 120_000_000
    return Image.open(source)


def jpeg(im, cote=1568):
    from PIL import ImageOps
    im = ImageOps.exif_transpose(im).convert("RGB")
    im.thumbnail((cote, cote))
    b = io.BytesIO()
    im.save(b, "JPEG", quality=88)
    return base64.b64encode(b.getvalue()).decode("ascii")


def ocr(im):
    """Reconnaissance de texte de Windows, sur ce PC."""
    from PIL import ImageOps
    im = ImageOps.exif_transpose(im).convert("RGB")
    im.thumbnail((2500, 2500))
    d = BASE / "cache"
    d.mkdir(parents=True, exist_ok=True)
    page = d / f"ocr-{os.getpid()}.png"
    im.save(page)
    try:
        r = subprocess.run(["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", str(ICI / "ocr.ps1"), str(page)],
                           capture_output=True, timeout=40, creationflags=SANS_FENETRE)
    finally:
        page.unlink(missing_ok=True)
    if r.returncode:
        raise Refus("La reconnaissance de texte de Windows ne répond pas. Ajoute une langue avec OCR dans Paramètres > Heure et langue > Langue.")
    return r.stdout.decode("utf-8-sig").strip() or "[aucun texte reconnu]"


def lire_image(f, images):
    with ouvrir_image(f) as im:
        n = getattr(im, "n_frames", 1)
        yield f"Image · {im.width} × {im.height}" + (f" · {n} vues" if n > 1 else "")
        if images is not None:
            images.append(jpeg(im))
            return
        for i in range(min(n, 10)):
            im.seek(i)
            yield garder(f, f"ocr{i}", lambda: ocr(im))


# ---------- documents ----------
def lire_pdf(f, images):
    exiger("documents")
    from pypdf import PdfReader
    import pypdfium2 as pdfium
    pdf = PdfReader(f)
    if pdf.is_encrypted and not pdf.decrypt(""):
        raise Refus("PDF protégé par un mot de passe. Ouvre-le et enregistre une copie sans mot de passe.")
    yield f"PDF · {len(pdf.pages)} page(s)"
    for n, page in enumerate(pdf.pages):
        try:
            t = page.extract_text() or ""
        except Exception:                        # page abîmée : la reconnaissance de texte prend le relais
            t = ""
        if t.strip():
            yield f"--- Page {n + 1}"
        else:
            def numeriser():
                with pdfium.PdfDocument(str(f)) as doc:
                    p = doc[n]
                    return ocr(p.render(scale=min(3, 2400 / max(p.get_size()))).to_pil())
            yield f"--- Page {n + 1} (numérisée, texte reconnu)"
            t = garder(f, f"page{n}", numeriser)
        yield t


def nom_court(el):
    return el.tag.rsplit("}", 1)[-1] if isinstance(el.tag, str) else ""


def texte_paragraphe(el):
    t = nom_court(el)
    if t in ("Fallback", "delText", "instrText", "annotation", "tracked-changes"):
        return ""                                # doublons, texte supprimé, codes de champ
    s = {"tab": "\t", "br": "\n", "cr": "\n", "line-break": "\n", "s": " "}.get(t, "")
    # Word met du texte seulement dans w:t ; OpenDocument, directement dans les paragraphes
    if el.text and (t in ("t", "p", "h", "span", "a") or "opendocument" in el.tag):
        s += el.text
    for e in el:
        s += texte_paragraphe(e)
        if "opendocument" in e.tag and e.tail:
            s += e.tail
    return s


def blocs(el):
    for e in el:
        t = nom_court(e)
        if t in ("p", "h"):
            yield texte_paragraphe(e).strip()
        elif t in ("tr", "table-row"):
            cases = []
            for c in e:
                if nom_court(c) in ("tc", "table-cell", "covered-table-cell"):
                    n = next((int(v) for k, v in c.attrib.items() if k.endswith("number-columns-repeated")), 1)
                    cases += [" ".join(x for x in blocs(c) if x)] * min(n, 50)
            yield "\t".join(cases).rstrip()
        elif t != "Fallback":
            yield from blocs(e)


def lire_xml_zip(f, membres):
    with zipfile.ZipFile(f) as z:
        if sum(e.file_size for e in z.infolist()) > 1024 * Mo:
            raise Refus("Document anormalement gros une fois ouvert (plus de 1 Go).")
        noms = set(z.namelist())
        for m, titre in membres:
            if m in noms:
                lignes = [x for x in blocs(ET.fromstring(z.read(m))) if x]
                if lignes and titre:
                    yield titre
                yield from lignes


def lire_word(f, images):
    yield "Document Word"
    yield from lire_xml_zip(f, [("word/document.xml", ""), ("word/footnotes.xml", "--- Notes de bas de page"), ("word/comments.xml", "--- Commentaires")])


def lire_odf(f, images):
    yield "Document OpenDocument"
    yield from lire_xml_zip(f, [("content.xml", "")])


def case(v):
    if v is None:
        return ""
    if isinstance(v, float) and v.is_integer():
        v = int(v)
    return str(v).replace("\r", "").replace("\n", " / ")


def lire_excel(f, images):
    exiger("documents")
    import openpyxl
    valeurs, formules = (openpyxl.load_workbook(f, read_only=True, data_only=d) for d in (True, False))
    try:
        yield f"Classeur Excel · {len(formules.sheetnames)} feuille(s). Les formules sont entre accolades, après leur valeur."
        for nom in formules.sheetnames:
            a, b = valeurs[nom], formules[nom]
            if not hasattr(b, "iter_rows"):
                yield f"--- Feuille : {nom} (graphique)"
                continue
            yield f"--- Feuille : {nom}"
            vides = 0
            for va, fo in zip(a.iter_rows(values_only=True), b.iter_rows(values_only=True)):
                ligne = "\t".join(f"{case(v)} {{{x}}}".strip() if isinstance(x, str) and x.startswith("=") else case(x) for v, x in zip(va, fo)).rstrip()
                vides = 0 if ligne else vides + 1
                if vides > 2000:                 # feuille mise en forme jusqu'à la dernière ligne
                    break
                if ligne:
                    yield ligne
    finally:
        valeurs.close()
        formules.close()


def lire_powerpoint(f, images):
    exiger("documents")
    from pptx import Presentation

    def formes(liste):
        for s in liste:
            if hasattr(s, "shapes"):
                yield from formes(s.shapes)
            elif getattr(s, "has_table", False) and s.has_table:
                for r in s.table.rows:
                    yield "\t".join(c.text.replace("\n", " / ") for c in r.cells)
            elif getattr(s, "has_chart", False) and s.has_chart:
                for p in s.chart.plots:
                    yield "[graphique] " + "\t".join(str(c) for c in p.categories)
                    for serie in p.series:
                        yield f"{serie.name}\t" + "\t".join(case(v) for v in serie.values)
            elif s.has_text_frame and s.text_frame.text.strip():
                yield s.text_frame.text
    diapos = Presentation(str(f)).slides
    yield f"Présentation PowerPoint · {len(diapos)} diapositive(s)"
    for n, d in enumerate(diapos, 1):
        yield f"--- Diapositive {n}"
        yield from formes(d.shapes)
        if d.has_notes_slide and d.notes_slide.notes_text_frame and d.notes_slide.notes_text_frame.text.strip():
            yield "[notes] " + d.notes_slide.notes_text_frame.text


# ---------- anciens formats d'Office (avant 2007) ----------
def nettoyer_word(t):
    t = re.sub(r"\x13[^\x13\x14\x15]*\x14?", "", t).replace("\x15", "")          # codes de champ (liens, numéros de page)
    t = t.replace("\x07", "\t").replace("\x1e", "-").replace("\xa0", " ")
    return re.sub(r"[\x00-\x08\x0e-\x1f]", "", re.sub(r"[\r\x0b\x0c]", "\n", t))


def lire_doc(ole):
    w = ole.openstream("WordDocument").read()
    drapeaux, = struct.unpack_from("<H", w, 0x0A)
    if drapeaux & 0x0100:
        raise Refus("Document protégé par un mot de passe.")
    if struct.unpack_from("<H", w, 2)[0] < 0xC1:
        raise Refus("Document Word antérieur à 1997 : ouvre-le et enregistre une copie en .docx.")
    table = ole.openstream("1Table" if drapeaux & 0x0200 else "0Table").read()
    debut, taille = struct.unpack_from("<II", w, 0x01A2)
    clx, i = table[debut:debut + taille], 0
    while i < len(clx) and clx[i] == 1:          # mises en forme avant la table des morceaux
        i += 3 + struct.unpack_from("<H", clx, i + 1)[0]
    if i >= len(clx) or clx[i] != 2:
        raise Refus("Document Word abîmé.")
    n = (struct.unpack_from("<I", clx, i + 1)[0] - 4) // 12
    pos = struct.unpack_from(f"<{n + 1}I", clx, i + 5)
    morceaux = []
    for k in range(n):
        fc, = struct.unpack_from("<I", clx, i + 5 + 4 * (n + 1) + 8 * k + 2)
        nb = pos[k + 1] - pos[k]
        if fc & 0x40000000:
            o = (fc & 0x3FFFFFFF) // 2
            morceaux.append(w[o:o + nb].decode("cp1252", "replace"))
        else:
            morceaux.append(w[fc:fc + 2 * nb].decode("utf-16-le", "replace"))
    yield "Document Word (ancien format)"
    yield nettoyer_word("".join(morceaux))


def lire_ppt(ole):
    d = ole.openstream("PowerPoint Document").read()

    def atomes(a, b, chemin):
        while a + 8 <= b:
            v, genre, n = struct.unpack_from("<HHI", d, a)
            a += 8
            fin = min(a + n, b)
            if genre == 1011 or genre == 1006:
                yield "diapo", chemin, v >> 4
            if v & 15 == 15:
                yield from atomes(a, fin, chemin + ((genre, v >> 4),))
            elif genre in (4000, 4008):
                yield "texte", chemin, d[a:fin].decode("utf-16-le" if genre == 4000 else "cp1252", "replace")
            a = fin
    yield "Présentation PowerPoint (ancien format)"
    n, vus = 0, set()
    for genre, chemin, x in atomes(0, len(d), ()):
        if any(g == 1016 or (g == 4080 and inst != 0) for g, inst in chemin):
            continue                             # modèles de diapositives et notes
        if genre == "diapo":
            if chemin and chemin[-1] == (4080, 0):
                n += 1
                yield f"--- Diapositive {n}"
        elif any(g in (4080, 1006) for g, _ in chemin):
            t = re.sub(r"[\r\x0b]", "\n", x).strip()
            if t and t not in vus:
                vus.add(t)
                yield t


def lire_xls(f):
    import xlrd
    try:
        c = xlrd.open_workbook(str(f), on_demand=True, logfile=io.StringIO())
    except xlrd.XLRDError as e:
        raise Refus("Classeur protégé par un mot de passe." if "encrypt" in str(e).lower() else f"Classeur illisible : {str(e)[:150]}") from None
    yield f"Classeur Excel (ancien format) · {c.nsheets} feuille(s)"
    for nom in c.sheet_names():
        s = c.sheet_by_name(nom)
        yield f"--- Feuille : {nom}"
        for r in range(s.nrows):
            ligne = []
            for x in s.row(r):
                v = x.value
                if x.ctype == xlrd.XL_CELL_DATE:
                    with contextlib.suppress(Exception):
                        v = xlrd.xldate_as_datetime(v, c.datemode)
                elif x.ctype == xlrd.XL_CELL_BOOLEAN:
                    v = "VRAI" if v else "FAUX"
                elif x.ctype == xlrd.XL_CELL_ERROR:
                    v = "#ERREUR"
                ligne.append(case(v))
            if any(ligne):
                yield "\t".join(ligne).rstrip()
        c.unload_sheet(nom)


def lire_msg(ole):
    def champ(code):
        for suffixe, enc in (("001F", "utf-16-le"), ("001E", "cp1252")):
            if ole.exists(f"__substg1.0_{code}{suffixe}"):
                return ole.openstream(f"__substg1.0_{code}{suffixe}").read().decode(enc, "replace").strip("\0 ")
        return ""
    yield "Message Outlook"
    for titre, code in (("Objet", "0037"), ("De", "0C1A"), ("À", "0E04")):
        yield f"{titre} : {champ(code)}"
    yield champ("1000")


def lire_ancien(f, images):
    exiger("documents")
    import olefile
    if not olefile.isOleFile(str(f)):            # souvent du RTF ou du HTML nommé .doc ou .xls
        yield from (lire_rtf if f.read_bytes()[:5] == b"{\\rtf" else lire_texte)(f, images)
        return
    with olefile.OleFileIO(str(f)) as ole:
        if ole.exists("WordDocument"):
            yield from lire_doc(ole)
        elif ole.exists("PowerPoint Document"):
            yield from lire_ppt(ole)
        elif ole.exists("Workbook") or ole.exists("Book"):
            yield from lire_xls(f)
        elif ole.exists("__properties_version1.0"):
            yield from lire_msg(ole)
        elif ole.exists("EncryptedPackage"):
            raise Refus("Document protégé par un mot de passe.")
        else:
            raise Refus("Ancien document Office non reconnu.")


# ---------- texte, RTF, courriel, livre ----------
def decoder(b):
    if b[:2] in (b"\xff\xfe", b"\xfe\xff"):
        return b.decode("utf-16", "replace")
    try:
        return b.decode("utf-8-sig")
    except UnicodeDecodeError:
        return b.decode("cp1252", "replace")


def lire_texte(f, images):
    b = f.read_bytes()
    if b[:2] not in (b"\xff\xfe", b"\xfe\xff") and (b"\0" in b[:65536] or sum(c < 32 and c not in (7, 8, 9, 10, 12, 13, 27) for c in b[:4096]) > 40):
        raise Refus(f"Format {f.suffix or 'sans extension'} non pris en charge (début du fichier : {b[:8].hex(' ')}). "
                    "Indique à l'utilisateur quel logiciel ou quelle bibliothèque gratuite sait l'ouvrir, et demande son accord avant de l'installer.")
    yield decoder(b)


def lire_rtf(f, images):
    s = f.read_bytes().decode("latin-1")
    out, pile, saute, uc, avaler = [], [], False, 1, 0
    ignorer = {"fonttbl", "colortbl", "stylesheet", "info", "pict", "object", "header", "footer", "themedata", "colorschememapping",
               "latentstyles", "datastore", "listtable", "listoverridetable", "generator", "rsidtbl", "fldinst", "xmlnstbl"}
    for m in re.finditer(r"\\([a-z]+)(-?\d+)? ?|\\'([0-9a-fA-F]{2})|\\(.)|([{}])|([^\\{}\r\n]+)", s, re.S | re.I):
        mot, arg, hexa, signe, acc, txt = m.groups()
        if acc == "{":
            pile.append((saute, uc))
        elif acc == "}":
            saute, uc = pile.pop() if pile else (False, 1)
        elif mot:
            if mot in ignorer:
                saute = True
            elif saute:
                pass
            elif mot in ("par", "line", "row", "sect", "page"):
                out.append("\n")
            elif mot in ("tab", "cell"):
                out.append("\t")
            elif mot == "uc":
                uc = int(arg or 1)
            elif mot == "u":
                out.append(chr(int(arg or 0) % 65536))
                avaler = uc
            elif mot in ("emdash", "endash", "bullet", "lquote", "rquote", "ldblquote", "rdblquote"):
                out.append({"emdash": "—", "endash": "–", "bullet": "•", "ldblquote": "“", "rdblquote": "”"}.get(mot, "’"))
        elif signe == "*":
            saute = True
        elif saute:
            pass
        elif hexa:
            if avaler:
                avaler -= 1
            else:
                out.append(bytes([int(hexa, 16)]).decode("cp1252", "replace"))
        elif signe:
            out.append({"~": " ", "_": "-", "-": ""}.get(signe, signe))
        elif txt:
            out.append(txt[avaler:])
            avaler = 0
    yield "Document RTF"
    yield "".join(out).encode("utf-16", "surrogatepass").decode("utf-16", "replace")


def sans_html(t):
    t = re.sub(r"(?is)<(script|style|head)\b.*?</\1>", "", t)
    return re.sub(r"\n\s*\n+", "\n", html.unescape(re.sub(r"<[^>]+>", "", re.sub(r"(?i)<(br|/p|/div|/h\d|/li|/tr)\b[^>]*>", "\n", t))))


def lire_courriel(f, images):
    import email
    import email.policy
    m = email.message_from_bytes(f.read_bytes(), policy=email.policy.default)
    yield "Courriel"
    for titre, cle in (("Objet", "subject"), ("De", "from"), ("À", "to"), ("Date", "date")):
        yield f"{titre} : {m.get(cle, '')}"
    corps = m.get_body(("plain", "html"))
    if corps:
        yield sans_html(corps.get_content()) if corps.get_content_type() == "text/html" else corps.get_content()
    jointes = [a.get_filename() or "sans nom" for a in m.iter_attachments()]
    if jointes:
        yield "Pièces jointes : " + ", ".join(jointes)


def lire_epub(f, images):
    yield "Livre EPUB"
    with zipfile.ZipFile(f) as z:
        for n in z.namelist():
            if n.lower().endswith((".xhtml", ".html", ".htm")) and z.getinfo(n).file_size < 20 * Mo:
                yield sans_html(decoder(z.read(n)))


# ---------- archives ----------
def nom_zip(e):
    # sans la marque UTF-8, le nom vient d'un ancien logiciel Windows (page de codes 850)
    return e.filename if e.flag_bits & 0x800 or e.filename.isascii() else e.filename.encode("cp437", "replace").decode("cp850", "replace")


def lancer(cmd):
    r = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, timeout=300, creationflags=SANS_FENETRE)
    return r.returncode, r.stdout, r.stderr


def contenu_archive(f):
    """[(nom, taille)], et la fonction qui ouvre un de ces fichiers en lecture."""
    if zipfile.is_zipfile(f):
        z = zipfile.ZipFile(f)
        d = {nom_zip(e): e for e in z.infolist() if not e.is_dir()}

        def ouvrir(nom):
            if d[nom].flag_bits & 1:
                raise Refus("Archive protégée par un mot de passe. Ouvre-la toi-même, puis joins les fichiers.")
            return z.open(d[nom])
        return [(n, e.file_size) for n, e in d.items()], ouvrir
    if f.suffix.lower() not in ARCHIVES_7Z and tarfile.is_tarfile(f):
        t = tarfile.open(f)
        d = {e.name: e for e in t.getmembers() if e.isfile()}
        return [(n, e.size) for n, e in d.items()], lambda nom: t.extractfile(d[nom])
    if f.suffix.lower() in (".gz", ".bz2", ".xz"):
        import bz2
        import gzip
        import lzma
        m = {".gz": gzip, ".bz2": bz2, ".xz": lzma}[f.suffix.lower()]
        return [(f.stem, 0)], lambda nom: m.open(f)
    exiger("archives")
    sept, liste = installer.sept_zip(), []
    if sept:
        code, sortie, err = lancer([sept, "l", "-slt", "-ba", "-sccUTF-8", "-p", "--", str(f)])
        for bloc in re.split(r"\r?\n\r?\n", sortie.decode("utf-8", "replace")):
            c = dict(x.split(" = ", 1) for x in bloc.splitlines() if " = " in x)
            if c.get("Path") and c.get("Folder", "-") != "+" and not c.get("Attributes", "").startswith("D"):
                liste.append((c["Path"], int(c.get("Size") or 0)))
        cmd = [sept, "e", "-so", "-spd", "-p", "-bd", "--", str(f)]
    else:
        tar = installer.tar_windows()
        code, sortie, err = lancer([tar, "-tvf", str(f)])
        for x in sortie.decode("mbcs" if os.name == "nt" else "utf-8", "replace").splitlines():
            m = re.match(r"-\S+\s+\d+\s+\S+\s+\S+\s+(\d+)\s+\S+\s+\S+\s+\S+\s(.+)", x)
            if m:
                liste.append((m[2], int(m[1])))
        cmd = [tar, "-xOf", str(f), "--"]
    if code and not liste:
        t = (err + sortie).decode("utf-8", "replace").lower()
        raise Refus("Archive protégée par un mot de passe. Ouvre-la toi-même, puis joins les fichiers." if "password" in t or "encrypted" in t or "passphrase" in t
                    else "Archive illisible ou abîmée.")

    @contextlib.contextmanager
    def ouvrir(nom):
        n = nom if sept else re.sub(r"([\\\[\]*?])", r"\\\1", nom)
        with subprocess.Popen(cmd + [n], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, creationflags=SANS_FENETRE) as p:
            yield p.stdout
    return liste, ouvrir


def extraire(f, membre):
    """Copie un fichier de l'archive dans Données\\Lecture\\extraits, sous un nom à nous : aucun chemin de l'archive n'est suivi."""
    premier, _, reste = membre.replace("!\\", "!/").partition("!/")
    liste, ouvrir = contenu_archive(f)
    voulu = premier.replace("\\", "/").strip("/").lower()
    trouves = [x for x in liste if x[0].replace("\\", "/").strip("/").lower() == voulu] or \
              [x for x in liste if x[0].replace("\\", "/").lower().rsplit("/", 1)[-1] == voulu]
    if len(trouves) != 1:
        raise Refus(("Plusieurs fichiers portent ce nom" if trouves else "Ce fichier n'est pas dans l'archive") + ". Donne le nom complet affiché dans la liste.")
    nom, taille = trouves[0]
    if taille > MAX_EXTRAIT:
        raise Refus("Fichier trop gros pour être extrait ici (plus de 4 Go).")
    ext = re.sub(r"[^A-Za-z0-9.]", "", Path(nom.replace("\\", "/")).suffix)[:12]
    d = BASE / "extraits"
    d.mkdir(parents=True, exist_ok=True)
    cible = d / (cle_fichier(f, nom) + ext)
    if not cible.exists():
        t = cible.with_name(cible.name + f".{os.getpid()}.part")
        n = 0
        try:
            with ouvrir(nom) as src, open(t, "wb") as dst:
                while bloc := src.read(Mo):
                    n += len(bloc)
                    if n > MAX_EXTRAIT:
                        raise Refus("Fichier trop gros une fois extrait (plus de 4 Go).")
                    dst.write(bloc)
            if n < taille:
                raise Refus("Extraction incomplète : archive abîmée ou protégée par un mot de passe.")
            t.replace(cible)
        finally:
            t.unlink(missing_ok=True)
    return extraire(cible, reste) if reste else cible


def lire_archive(f, images):
    liste, _ = contenu_archive(f)
    total = sum(t for _, t in liste)
    yield f"Archive {f.suffix.lstrip('.').upper()} · {len(liste)} fichier(s)" + (f" · {octets(total)} une fois ouverte" if total else "")
    for nom, t in liste:
        yield f"{nom}\t{octets(t)}" if t else nom


# ---------- audio et vidéo ----------
def charger_whisper():
    exiger_lib = str(LIB)
    if exiger_lib not in sys.path:
        sys.path.insert(1, exiger_lib)
    # faster_whisper n'utilise ces modules que pour télécharger ses modèles : ils ne sont pas installés
    for m in ("huggingface_hub", "requests"):
        sys.modules.setdefault(m, types.ModuleType(m))
    from faster_whisper import WhisperModel
    return WhisperModel(str(BASE / "modele"), device="cpu", compute_type="int8", cpu_threads=max(2, min(12, (os.cpu_count() or 4) // 2)))


def son(f, debut, fin):
    """Le son entre deux instants, à 16 kHz en mono."""
    import av
    import numpy as np
    morceaux = []
    with av.open(str(f)) as c:
        piste = c.streams.audio[0]
        if debut:
            c.seek(int(debut * 1_000_000))
        r = av.AudioResampler(format="s16", layout="mono", rate=16000)
        origine = float((piste.start_time or 0) * piste.time_base) if piste.time_base else 0.0
        premier = None
        for image in c.decode(piste):
            t = (image.time or 0.0) - origine
            if t >= fin:
                break
            if t + image.samples / image.sample_rate < debut:
                continue
            premier = t if premier is None else premier
            morceaux += [x.to_ndarray().reshape(-1) for x in r.resample(image)]
    if not morceaux:
        return np.zeros(0, np.float32), debut
    return np.concatenate(morceaux).astype(np.float32) / 32768.0, premier


def vues(f, longueur, nb):
    """Des images prises à intervalles réguliers."""
    import av
    with av.open(str(f)) as c:
        v = c.streams.video[0]
        v.codec_context.thread_type = "AUTO"
        for i in range(nb):
            t = longueur * (i + 0.5) / nb
            with contextlib.suppress(av.FFmpegError, StopIteration):
                c.seek(int(t * 1_000_000))
                im = None
                for im in c.decode(v):
                    if (im.time or t) >= t - 0.05:
                        break
                if im is not None:
                    yield t, im.to_image()


def lire_media(f, images):
    exiger("documents")
    exiger("voix")
    import av
    try:
        with av.open(str(f)) as c:
            longueur = (c.duration or 0) / 1_000_000
            v = next((s for s in c.streams.video if s.codec_context.width and not s.disposition & av.stream.Disposition.attached_pic), None)
            taille = (v.codec_context.width, v.codec_context.height) if v else None
            a_son = bool(c.streams.audio)
    except av.FFmpegError:
        raise Refus("Vidéo ou son illisible : fichier abîmé ou protégé.") from None
    yield f"{'Vidéo' if taille else 'Audio'} · durée {duree(longueur)}" + (f" · {taille[0]} × {taille[1]}" if taille else "") + ("" if a_son else " · sans son")
    if taille and longueur:
        nb = 6 if longueur > 6 else 3
        if images is not None:
            instants = []
            for t, im in vues(f, longueur, nb):
                images.append(jpeg(im, 768))
                instants.append(duree(t))
            yield "Images jointes, prises à : " + ", ".join(instants)
        else:
            textes = garder(f, "vues", lambda: [[duree(t), ocr(im)] for t, im in vues(f, longueur, nb)])
            avant = ""
            for t, x in textes:
                if not x.startswith("[aucun") and x != avant:
                    avant = x
                    yield f"[{t}] texte visible : " + " / ".join(x.splitlines())
    if not a_son:
        return
    yield "--- Paroles (transcription automatique, à vérifier pour les noms et les chiffres)"
    modele, langue, rien = None, None, True
    for d in range(0, max(1, int(longueur + 0.999)), TRANCHE):
        def transcrire():
            nonlocal modele
            modele = modele or charger_whisper()
            pcm, depart = son(f, d, min(d + TRANCHE, longueur or 1e9))
            if len(pcm) < 1600:
                return {"langue": langue, "lignes": []}
            segments, info = modele.transcribe(pcm, language=langue, vad_filter=True, beam_size=5, condition_on_previous_text=False)
            lignes = [[depart + s.start, s.text.strip()] for s in segments if s.text.strip()]
            return {"langue": info.language if lignes and info.language_probability > 0.6 else langue, "lignes": lignes}
        r = garder(f, f"paroles{d}", transcrire)
        langue = r["langue"]
        for t, x in r["lignes"]:
            rien = False
            yield f"[{duree(t)}] {x}"
    if rien:
        yield "[aucune parole reconnue]"


# ---------- choix du lecteur ----------
def lecteur(f):
    e = f.suffix.lower()
    for exts, l in ((IMAGES, lire_image), ({".pdf"}, lire_pdf), (WORD, lire_word), (EXCEL, lire_excel), (PPT, lire_powerpoint), (ODF, lire_odf),
                    (ANCIENS, lire_ancien), ({".rtf"}, lire_rtf), ({".eml"}, lire_courriel), ({".epub"}, lire_epub), (AUDIO, lire_media)):
        if e in exts:
            return l
    with open(f, "rb") as x:
        d = x.read(16)
    if e in VIDEO and (e != ".ts" or d[:1] == b"G"):      # .ts : vidéo, ou programme TypeScript
        return lire_media
    if e in ARCHIVES:
        return lire_archive
    # extension inconnue ou absente : le début du fichier dit ce que c'est
    for s, l in ((b"%PDF", lire_pdf), (b"\x89PNG", lire_image), (b"\xff\xd8\xff", lire_image), (b"PK\x03\x04", lire_archive), (b"Rar!", lire_archive),
                 (b"7z\xbc\xaf", lire_archive), (b"\xd0\xcf\x11\xe0", lire_ancien), (b"{\\rtf", lire_rtf), (b"ID3", lire_media), (b"\x1aE\xdf\xa3", lire_media)):
        if d.startswith(s):
            return l
    return lire_media if d[4:8] == b"ftyp" else lire_texte


def lire(fichier, debut=1, budget=12000, lignes=400, nb_images=0, membre=""):
    f = Path(fichier)
    if not f.is_file():
        raise Refus("Fichier introuvable.")
    menage()
    if membre:
        f = extraire(f, membre)
    l = lecteur(f)
    if l not in (lire_media, lire_archive) and f.stat().st_size > MAX_DOC:
        raise Refus("Document de plus de 256 Mo : découpe-le d'abord.")
    # les images accompagnent seulement la première page de texte
    images = [] if nb_images and debut <= 1 else None
    out, taille, n, suite = [], 0, 0, None
    for segment in l(f, images):
        for ligne in str(segment).splitlines():
            for bout in re.findall(r".{1,1500}", ligne):
                n += 1
                if n < debut:
                    continue
                if out and (taille + len(bout) > budget or len(out) >= lignes):
                    suite = n
                    break
                out.append(bout)
                taille += len(bout) + 1
            if suite:
                break
        if suite:
            break
    return {"ok": True, "texte": "\n".join(out) or "[Rien à lire à partir de cette ligne]", "suite": suite, "images": images or [], "manque": None}


def reponse(*a):
    try:
        return lire(*a)
    except Manque as m:
        t = installer.taille(m.cle)
        return {"ok": False, "manque": m.cle, "suite": None, "images": [],
                "texte": f"Il manque le composant « {installer.NOMS[m.cle]} » ({octets(t)}, gratuit) pour ouvrir ce fichier."}
    except Refus as e:
        return {"ok": False, "manque": None, "suite": None, "images": [], "texte": str(e)}
    except Exception as e:
        return {"ok": False, "manque": None, "suite": None, "images": [], "texte": f"Lecture impossible : fichier abîmé ou inhabituel ({type(e).__name__} : {str(e)[:160]})."}


if __name__ == "__main__":
    if os.name == "nt":                          # laisse le PC et Qwen prioritaires pendant une longue transcription
        import ctypes
        ctypes.windll.kernel32.SetPriorityClass(ctypes.windll.kernel32.GetCurrentProcess(), 0x4000)
    a = sys.argv[1:]
    if not a:
        print(__doc__)
        sys.exit(2)
    try:
        nombres = [int(x) for x in a[1:5]]
    except ValueError:
        nombres = []
    r = reponse(a[0], *(nombres + [1, 12000, 400, 0][len(nombres):]), a[5] if len(a) > 5 else "")
    print(json.dumps(r, ensure_ascii=True))
    sys.exit(0 if r["ok"] else 1)
