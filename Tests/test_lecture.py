"""Lecteur de fichiers commun (Qwen pour Claude/lecture) : un vrai fichier de chaque format, créé puis relu."""
import gzip
import io
import json
import os
import struct
import subprocess
import sys
import tarfile
import tempfile
import unittest
import zipfile
import zlib
from pathlib import Path

RACINE = Path(__file__).resolve().parent.parent
DOSSIER = RACINE / "Qwen pour Claude" / "lecture"
sys.path.insert(0, str(DOSSIER))
import installer  # noqa: E402
import lecture  # noqa: E402

DOCUMENTS = installer.present("documents")
if DOCUMENTS:
    sys.path.insert(1, str(installer.LIB))


def vint(n):
    b = bytearray()
    while True:
        b.append(n & 127 | (128 if n > 127 else 0))
        n >>= 7
        if not n:
            return bytes(b)


def rar5(fichiers):
    """Archive RAR 5 sans compression : aucun logiciel gratuit ne sait en créer."""
    def bloc(corps, donnees=b""):
        t = vint(len(corps)) + corps
        return struct.pack("<I", zlib.crc32(t)) + t + donnees
    r = b"Rar!\x1a\x07\x01\x00" + bloc(vint(1) + vint(0) + vint(0))
    for nom, d in fichiers.items():
        n = nom.encode()
        r += bloc(vint(2) + vint(2) + vint(len(d)) + vint(4) + vint(len(d)) + vint(32) + struct.pack("<I", zlib.crc32(d)) + vint(0) + vint(0) + vint(len(n)) + n, d)
    return r + bloc(vint(5) + vint(0) + vint(0))


class Lecteur(unittest.TestCase):
    def setUp(self):
        self.t = tempfile.TemporaryDirectory()
        self.d = Path(self.t.name)
        self.base = lecture.BASE
        lecture.BASE = self.d / "lecture"            # caches et extraits de l'essai, à part

    def tearDown(self):
        lecture.BASE = self.base
        self.t.cleanup()

    def lire(self, nom, donnees=None, **k):
        f = self.d / nom
        if donnees is not None:
            f.write_bytes(donnees)
        r = lecture.reponse(str(f), *[k.get(x, v) for x, v in (("debut", 1), ("budget", 12000), ("lignes", 400), ("images", 0), ("membre", ""))])
        json.dumps(r)
        return r

    def contient(self, r, *mots):
        self.assertTrue(r["ok"], r["texte"])
        for m in mots:
            self.assertIn(m, r["texte"])

    # ---------- sans composant ----------
    def test_textes(self):
        self.contient(self.lire("a.txt", "été ça".encode("cp1252")), "été ça")
        self.contient(self.lire("b.csv", "\ufeffnom;prix\né;3".encode("utf-8")), "nom;prix")
        self.contient(self.lire("c.log", "données".encode("utf-16")), "données")
        self.contient(self.lire("d.ts", b"const a: number = 1;"), "const a")
        self.assertEqual(self.lire("vide.txt", b"")["ok"], True)

    def test_suite(self):
        t = "\n".join(f"ligne {i}" for i in range(1, 101)).encode()
        a = self.lire("long.txt", t, lignes=40)
        self.assertEqual(a["suite"], 41)
        b = self.lire("long.txt", None, debut=41, lignes=100)
        self.assertTrue(b["texte"].startswith("ligne 41"))
        self.assertIsNone(b["suite"])
        self.assertEqual(self.lire("large.txt", b"x" * 5000, budget=100)["suite"], 2)      # avance toujours

    def test_inconnu_et_absent(self):
        r = self.lire("x.blob", bytes(range(256)) * 40)
        self.assertFalse(r["ok"])
        self.assertIn("non pris en charge", r["texte"])
        self.assertIn("introuvable", self.lire("absent.pdf")["texte"])

    def test_rtf(self):
        r = self.lire("a.rtf", rb"{\rtf1\ansi{\fonttbl{\f0 Arial;}}{\*\generator Riched;}Caf\'e9 \b cr\'e8me\b0\par Prix\tab \u8364?5\par}")
        self.contient(r, "Café crème", "Prix\t€5")
        self.assertNotIn("Arial", r["texte"])
        self.assertNotIn("Riched", r["texte"])

    def test_courriel_et_livre(self):
        from email.message import EmailMessage
        m = EmailMessage()
        m["Subject"], m["From"], m["To"] = "Réunion", "a@exemple.fr", "b@exemple.fr"
        m.set_content("À mardi.")
        m.add_attachment(b"x", maintype="application", subtype="pdf", filename="plan.pdf")
        self.contient(self.lire("a.eml", bytes(m)), "Réunion", "À mardi.", "plan.pdf")
        b = io.BytesIO()
        with zipfile.ZipFile(b, "w") as z:
            z.writestr("OEBPS/ch1.xhtml", "<html><head><title>non</title></head><body><h1>Chapitre 1</h1><p>L&#39;été</p></body></html>")
        r = self.lire("a.epub", b.getvalue())
        self.contient(r, "Chapitre 1", "L'été")
        self.assertNotIn("<", r["texte"])

    def test_opendocument(self):
        ns = 'xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" ' \
             'xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0"'
        corps = f'<office:document-content {ns}><office:body><text:p>Bon<text:span>jour</text:span> à tous</text:p><table:table><table:table-row>' \
                '<table:table-cell><text:p>Vis</text:p></table:table-cell><table:table-cell table:number-columns-repeated="2"/><table:table-cell><text:p>12</text:p>' \
                '</table:table-cell></table:table-row></table:table></office:body></office:document-content>'
        b = io.BytesIO()
        with zipfile.ZipFile(b, "w") as z:
            z.writestr("content.xml", corps)
        self.contient(self.lire("a.ods", b.getvalue()), "Bonjour à tous", "Vis\t\t\t12")

    # ---------- archives ----------
    def test_zip(self):
        dedans = io.BytesIO()
        with zipfile.ZipFile(dedans, "w") as z:
            z.writestr("fond.txt", "tout au fond")
        b = io.BytesIO()
        with zipfile.ZipFile(b, "w", zipfile.ZIP_DEFLATED) as z:
            z.writestr("dossier/été.txt", "contenu été")
            z.writestr("../../evasion.txt", "dehors")
            z.writestr("a/x.txt", "1")
            z.writestr("b/x.txt", "2")
            z.writestr("sous.zip", dedans.getvalue())
        self.contient(self.lire("a.zip", b.getvalue()), "5 fichier(s)", "dossier/été.txt")
        self.contient(self.lire("a.zip", membre="dossier/été.txt"), "contenu été")
        self.contient(self.lire("a.zip", membre="été.txt"), "contenu été")
        self.contient(self.lire("a.zip", membre="sous.zip!/fond.txt"), "tout au fond")
        self.assertIn("Plusieurs", self.lire("a.zip", membre="x.txt")["texte"])
        self.assertIn("n'est pas dans", self.lire("a.zip", membre="rien.txt")["texte"])
        self.contient(self.lire("a.zip", membre="../../evasion.txt"), "dehors")
        self.assertEqual([p.name for p in self.d.rglob("evasion*")], [])                  # jamais écrit sous ce nom

    def test_tar_et_gz(self):
        b = io.BytesIO()
        with tarfile.open(fileobj=b, mode="w:gz") as t:
            i = tarfile.TarInfo("notes/a.txt")
            i.size = 5
            t.addfile(i, io.BytesIO(b"salut"))
        self.contient(self.lire("a.tar.gz", b.getvalue()), "notes/a.txt")
        self.contient(self.lire("a.tar.gz", membre="a.txt"), "salut")
        self.contient(self.lire("journal.txt.gz", gzip.compress(b"ligne")), "journal.txt")
        self.contient(self.lire("journal.txt.gz", membre="journal.txt"), "ligne")

    def rar(self):
        self.contient(self.lire("a.rar", rar5({"dossier/note.txt": b"dans le rar", "b[1].txt": b"crochets"})), "2 fichier(s)", "note.txt")
        self.contient(self.lire("a.rar", membre="dossier/note.txt"), "dans le rar")
        self.contient(self.lire("a.rar", membre="b[1].txt"), "crochets")

    @unittest.skipUnless(installer.sept_zip(), "7-Zip absent")
    def test_rar_7z_avec_7zip(self):
        self.rar()
        (self.d / "note.txt").write_text("dans le 7z", encoding="utf-8")
        subprocess.run([installer.sept_zip(), "a", str(self.d / "b.7z"), str(self.d / "note.txt")], capture_output=True, check=True)
        self.contient(self.lire("b.7z", membre="note.txt"), "dans le 7z")
        subprocess.run([installer.sept_zip(), "a", "-psecret", "-mhe=on", str(self.d / "c.7z"), str(self.d / "note.txt")], capture_output=True, check=True)
        self.assertIn("mot de passe", self.lire("c.7z")["texte"])

    @unittest.skipUnless(installer.tar_windows(), "tar.exe trop ancien")
    def test_rar_avec_windows(self):
        avant = installer.sept_zip
        installer.sept_zip = lambda: ""
        try:
            self.rar()
        finally:
            installer.sept_zip = avant

    # ---------- composant absent ----------
    def test_manque(self):
        avant = installer.present
        installer.present = lambda c: False
        try:
            for nom, donnees, cle in (("a.pdf", b"%PDF-1.4", "documents"), ("a.mp4", b"\0\0\0\x18ftypmp42", "documents"), ("a.rar", rar5({"a": b"b"}), "archives")):
                r = self.lire(nom, donnees)
                self.assertEqual((r["ok"], r["manque"]), (False, cle))
            self.contient(self.lire("a.txt", b"toujours lisible"), "toujours lisible")
            installer.present = lambda c: c == "documents"
            self.assertEqual(self.lire("a.mp3", b"ID3")["manque"], "voix")
        finally:
            installer.present = avant

    # ---------- avec les bibliothèques ----------
    @unittest.skipUnless(DOCUMENTS, "composant documents absent")
    def test_word(self):
        import docx
        d = docx.Document()
        d.add_heading("Devis", 1)
        d.add_paragraph("Très bon marché")
        t = d.add_table(1, 2)
        t.cell(0, 0).text, t.cell(0, 1).text = "Vis", "12 €"
        d.save(self.d / "a.docx")
        self.contient(self.lire("a.docx"), "Devis", "Très bon marché", "Vis\t12 €")

    @unittest.skipUnless(DOCUMENTS, "composant documents absent")
    def test_excel(self):
        import openpyxl
        c = openpyxl.Workbook()
        c.active.title = "Été"
        c.active.append(["Article", "Prix"])
        c.active.append(["Vis", 12.0])
        c.active["B3"] = "=SUM(B2:B2)"
        c.save(self.d / "a.xlsx")
        self.contient(self.lire("a.xlsx"), "Feuille : Été", "Vis\t12", "{=SUM(B2:B2)}")

    @unittest.skipUnless(DOCUMENTS, "composant documents absent")
    def test_powerpoint(self):
        from pptx import Presentation
        from pptx.util import Inches
        p = Presentation()
        s = p.slides.add_slide(p.slide_layouts[5])
        s.shapes.title.text = "Bilan"
        s.shapes.add_table(1, 2, 0, 0, Inches(2), Inches(1)).table.cell(0, 1).text = "case"
        s.notes_slide.notes_text_frame.text = "à dire"
        p.save(self.d / "a.pptx")
        self.contient(self.lire("a.pptx"), "Diapositive 1", "Bilan", "\tcase", "[notes] à dire")

    @unittest.skipUnless(DOCUMENTS and os.name == "nt", "composant documents absent")
    def test_pdf_image_et_scan(self):
        from PIL import Image, ImageDraw, ImageFont
        from reportlab.pdfgen import canvas
        im = Image.new("RGB", (1000, 300), "white")
        ImageDraw.Draw(im).text((60, 90), "FACTURE 2048", fill="black", font=ImageFont.truetype("arial.ttf", 96))
        im.save(self.d / "a.png")
        c = canvas.Canvas(str(self.d / "a.pdf"))
        c.drawString(80, 700, "Page de texte")
        c.showPage()
        c.drawImage(str(self.d / "a.png"), 40, 400, 500, 150)
        c.save()
        self.contient(self.lire("a.pdf"), "2 page(s)", "Page de texte", "numérisée", "FACTURE 2048")
        self.contient(self.lire("a.png"), "1000 × 300", "FACTURE 2048")
        r = self.lire("a.png", images=1)
        self.assertEqual(len(r["images"]), 1)
        self.contient(self.lire("sans-extension", (self.d / "a.pdf").read_bytes()), "Page de texte")
        self.assertFalse(self.lire("casse.pdf", b"%PDF-1.4 rien")["ok"])

    @unittest.skipUnless(DOCUMENTS and Path("C:/Windows/System32/MSDRM/MsoIrmProtector.doc").exists(), "fichiers d'exemple de Windows absents")
    def test_anciens_office(self):
        for e, m in (("doc", "document"), ("xls", "workbook"), ("ppt", "presentation")):
            r = lecture.reponse(f"C:/Windows/System32/MSDRM/MsoIrmProtector.{e}", 1, 4000, 100, 0, "")
            self.contient(r, f"This {m} has been IRM protected by policy")


class Serveur(unittest.TestCase):
    def appels(self, projet, base, *args, vision="0"):
        reqs = [{"jsonrpc": "2.0", "id": 0, "method": "initialize", "params": {"protocolVersion": "2025-06-18"}}, {"jsonrpc": "2.0", "method": "notifications/initialized"},
                {"jsonrpc": "2.0", "id": 1, "method": "tools/list"}] + [{"jsonrpc": "2.0", "id": i + 2, "method": "tools/call", "params": {"name": "lire", "arguments": a}} for i, a in enumerate(args)]
        p = subprocess.run([sys.executable, "-I", "-B", str(DOSSIER / "serveur.py")], input="".join(json.dumps(r) + "\n" for r in reqs).encode(), capture_output=True, timeout=60,
                           env=dict(os.environ, CLAUDE_PROJECT_DIR=str(projet), HUB_LECTURE=str(base), HUB_LECTURE_VISION=vision))
        return [json.loads(l) for l in p.stdout.splitlines()]

    def test_acces(self):
        with tempfile.TemporaryDirectory() as t:
            t = Path(t)
            projet, base = t / "projet", t / "lecture"
            projet.mkdir()
            base.mkdir()
            (projet / "a.txt").write_text("dans le projet", encoding="utf-8")
            (t / "secret.txt").write_text("privé", encoding="utf-8")
            (t / "joint é.txt").write_text("joint", encoding="utf-8")
            (base / "joints.txt").write_text(f"{t / 'joint é.txt'}\n", encoding="utf-8")
            r = self.appels(projet, base, {"path": "a.txt"}, {"path": str(t / "secret.txt")}, {"path": "../secret.txt"}, {"path": str(t / "joint é.txt")},
                            {"path": "a.txt", "autre": 1}, {"path": "a.txt", "start_line": 0})
            self.assertEqual(len(r), 8)                                                  # rien pour la notification
            self.assertEqual([t["name"] for t in r[1]["result"]["tools"]], ["lire"])
            textes = [x["result"]["content"][0]["text"] for x in r[2:]]
            self.assertIn("dans le projet", textes[0])
            for i in (1, 2):
                self.assertTrue(r[2 + i]["result"]["isError"])
                self.assertNotIn("privé", textes[i])
            self.assertIn("joint", textes[3])
            self.assertTrue(r[6]["result"]["isError"] and r[7]["result"]["isError"])

    def test_composant_absent(self):
        with tempfile.TemporaryDirectory() as t:
            t = Path(t)
            (t / "a.pdf").write_bytes(b"%PDF-1.4")
            r = self.appels(t, t / "vide", {"path": "a.pdf"})[-1]["result"]
            self.assertTrue(r["isError"])
            self.assertIn("[[installer:documents]]", r["content"][0]["text"])


class Installation(unittest.TestCase):
    def test_exigences(self):
        e = installer.exigences()
        for cle in ("documents", "voix"):
            for p in e[cle]["paquets"]:
                for r in p["roues"]:
                    self.assertRegex(r["sha256"], "^[0-9a-f]{64}$")
                    self.assertTrue(r["url"].startswith("https://files.pythonhosted.org/") and r["taille"] > 0)
                self.assertTrue({12, 13} <= {v for r in p["roues"] for v in r["python"]}, p["nom"])
        self.assertTrue(all("/resolve/536b0662" in f["url"] for f in e["voix"]["modele"]["fichiers"]))

    def test_roue_malveillante(self):
        with tempfile.TemporaryDirectory() as t:
            f = Path(t) / "x.whl"
            with zipfile.ZipFile(f, "w") as z:
                z.writestr("../dehors.py", "x")
            (Path(t) / "lib").mkdir()
            with self.assertRaises(RuntimeError):
                installer.poser_roue(f, Path(t) / "lib")
            self.assertFalse((Path(t) / "dehors.py").exists())


if __name__ == "__main__":
    unittest.main()
