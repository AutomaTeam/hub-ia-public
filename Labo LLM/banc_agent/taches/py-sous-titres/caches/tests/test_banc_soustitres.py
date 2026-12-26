"""Tests caches du banc : conformite a SPEC.md."""
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from soustitres.convert import convertir

RACINE = Path(__file__).resolve().parents[1]


def cue(debut, fin, *lignes, haut=False):
    return "%s --> %s%s\n%s\n" % (debut, fin, " line:0" if haut else "", "\n".join(lignes))


def vtt(*cues):
    return "WEBVTT\n\n" + "\n".join(cues)


A = "1\n00:00:01,000 --> 00:00:02,000\nUn\n\n2\n00:00:03,000 --> 00:00:04,000\nDeux\n"
VA = vtt(cue("00:00:01.000", "00:00:02.000", "Un"), cue("00:00:03.000", "00:00:04.000", "Deux"))


class Encodages(unittest.TestCase):
    def test_bom_utf8(self):
        self.assertEqual(convertir(b"\xef\xbb\xbf" + "1\n00:00:01,000 --> 00:00:02,000\nÉté\n".encode("utf-8"))[0],
                         vtt(cue("00:00:01.000", "00:00:02.000", "Été")))

    def test_utf16_avec_bom(self):
        texte = "1\r\n00:00:01,000 --> 00:00:02,000\r\nGarçon\r\n"
        attendu = vtt(cue("00:00:01.000", "00:00:02.000", "Garçon"))
        self.assertEqual(convertir(b"\xff\xfe" + texte.encode("utf-16-le"))[0], attendu)
        self.assertEqual(convertir(b"\xfe\xff" + texte.encode("utf-16-be"))[0], attendu)

    def test_windows_1252(self):
        self.assertEqual(convertir("1\n00:00:01,000 --> 00:00:02,000\nDéjà là ?\n".encode("cp1252"))[0],
                         vtt(cue("00:00:01.000", "00:00:02.000", "Déjà là ?")))

    def test_fins_de_ligne_crlf_et_cr(self):
        self.assertEqual(convertir(A.replace("\n", "\r\n").encode())[0], VA)
        self.assertEqual(convertir(A.replace("\n", "\r").encode())[0], VA)


class Decoupage(unittest.TestCase):
    def test_numeros_absents_et_lignes_vides_en_trop(self):
        srt = "\n\n00:00:01,000 --> 00:00:02,000\nUn\n\n\n\n  00:00:03,000 --> 00:00:04,000  \n  Deux  \n\n\n"
        self.assertEqual(convertir(srt.encode())[0], VA)

    def test_formats_de_temps(self):
        srt = ("1\n0:00:01.5 --> 0:00:02,05\nA\n\n2\n00:00:03 --> 00:00:04,7\nB\n\n"
               "3\n00:00:05,000-->00:00:06,000 X1:10 X2:20 Y1:5 Y2:9\nC\n")
        self.assertEqual(convertir(srt.encode())[0], vtt(cue("00:00:01.500", "00:00:02.050", "A"),
                                                       cue("00:00:03.000", "00:00:04.700", "B"),
                                                       cue("00:00:05.000", "00:00:06.000", "C")))

    def test_grandes_heures(self):
        srt = "1\n12:34:56,789 --> 12:34:57,000\nTard\n"
        self.assertEqual(convertir(srt.encode())[0], vtt(cue("12:34:56.789", "12:34:57.000", "Tard")))


class Ignores(unittest.TestCase):
    def test_cues_invalides_avec_avertissement(self):
        srt = ("1\n00:00:01,000 --> 00:00:02,000\nBon\n\n2\n00:00:0x,000 --> 00:00:02,000\nIllisible\n\n"
               "3\n00:00:05,000 --> 00:00:04,000\nA l'envers\n\n4\n00:00:06,000 --> 00:00:07,000\n<font color=red></font>\n\n"
               "5\n00:00:08,000 --> 00:00:09,000\nBon aussi\n")
        sortie, avert = convertir(srt.encode())
        self.assertEqual(sortie, vtt(cue("00:00:01.000", "00:00:02.000", "Bon"), cue("00:00:08.000", "00:00:09.000", "Bon aussi")))
        self.assertEqual(len(avert), 3, avert)
        for n, a in zip((2, 3, 4), avert):
            self.assertRegex(a, r"\b%d\b" % n)

    def test_fichier_vide_ou_sans_cue(self):
        self.assertEqual(convertir(b"")[0], "WEBVTT\n")
        self.assertEqual(convertir(b"\n\n  \n")[0], "WEBVTT\n")
        self.assertEqual(convertir(b"1\npas un temps\ntexte\n")[0], "WEBVTT\n")


class Decalage(unittest.TestCase):
    def test_positif(self):
        self.assertEqual(convertir(A.encode(), 1500)[0], vtt(cue("00:00:02.500", "00:00:03.500", "Un"),
                                                             cue("00:00:04.500", "00:00:05.500", "Deux")))

    def test_negatif_coupe_et_supprime(self):
        srt = "1\n00:00:00,500 --> 00:00:01,000\nAvant\n\n2\n00:00:01,000 --> 00:00:03,000\nPendant\n\n3\n00:00:04,000 --> 00:00:05,000\nApres\n"
        sortie, avert = convertir(srt.encode(), -2000)
        self.assertEqual(sortie, vtt(cue("00:00:00.000", "00:00:01.000", "Pendant"), cue("00:00:02.000", "00:00:03.000", "Apres")))
        self.assertEqual(avert, [])


class Texte(unittest.TestCase):
    def un(self, *lignes):
        srt = "1\n00:00:01,000 --> 00:00:02,000\n" + "\n".join(lignes) + "\n"
        return convertir(srt.encode())[0]

    def test_balises_gardees_en_minuscules(self):
        self.assertEqual(self.un("<I>Hé</I> <b>gras</B> <u>s</u>"),
                         vtt(cue("00:00:01.000", "00:00:02.000", "<i>Hé</i> <b>gras</b> <u>s</u>")))

    def test_font_et_autres_balises_retirees(self):
        self.assertEqual(self.un('<font color="#ffff00">Jaune</font> <span class=x>ici</span>'),
                         vtt(cue("00:00:01.000", "00:00:02.000", "Jaune ici")))

    def test_caracteres_speciaux_echappes(self):
        self.assertEqual(self.un("Tom & Jerry : 3 < 5 > 2"),
                         vtt(cue("00:00:01.000", "00:00:02.000", "Tom &amp; Jerry : 3 &lt; 5 &gt; 2")))

    def test_balise_ass_en_haut(self):
        self.assertEqual(self.un("{\\an8}En haut"), vtt(cue("00:00:01.000", "00:00:02.000", "En haut", haut=True)))

    def test_autres_balises_ass_retirees(self):
        self.assertEqual(self.un("{\\an2}{\\pos(10,20)}Bas {\\i1}penche"),
                         vtt(cue("00:00:01.000", "00:00:02.000", "Bas penche")))

    def test_lignes_vides_internes(self):
        self.assertEqual(self.un("Un", "{\\i1}", "<font color=red></font>", "Deux"), vtt(cue("00:00:01.000", "00:00:02.000", "Un", "Deux")))


class Sortie(unittest.TestCase):
    def test_tri_par_debut_stable(self):
        srt = ("1\n00:00:05,000 --> 00:00:06,000\nTrois\n\n2\n00:00:01,000 --> 00:00:02,000\nUn\n\n"
               "3\n00:00:05,000 --> 00:00:07,000\nQuatre\n\n4\n00:00:01,000 --> 00:00:03,000\nDeux\n")
        self.assertEqual(convertir(srt.encode())[0], vtt(
            cue("00:00:01.000", "00:00:02.000", "Un"), cue("00:00:01.000", "00:00:03.000", "Deux"),
            cue("00:00:05.000", "00:00:06.000", "Trois"), cue("00:00:05.000", "00:00:07.000", "Quatre")))


class LigneDeCommande(unittest.TestCase):
    def lancer(self, *args):
        env = dict(os.environ, PYTHONPATH=str(RACINE), PYTHONIOENCODING="utf-8")
        return subprocess.run([sys.executable, "-m", "soustitres.convert", *args], cwd=RACINE, capture_output=True,
                              text=True, encoding="utf-8", errors="replace", timeout=60, env=env)

    def test_conversion_avec_decalage(self):
        with tempfile.TemporaryDirectory() as d:
            src, dst = Path(d) / "a.srt", Path(d) / "a.vtt"
            src.write_bytes(("1\n00:00:01,000 --> 00:00:02,000\nÉté\n\n2\n00:00:0x --> 1\nmauvais\n").encode("cp1252"))
            r = self.lancer(str(src), str(dst), "--decalage", "1000")
            self.assertEqual(r.returncode, 0, r.stderr)
            octets = dst.read_bytes()
            self.assertFalse(octets.startswith(b"\xef\xbb\xbf"))
            self.assertEqual(octets.decode("utf-8"), vtt(cue("00:00:02.000", "00:00:03.000", "Été")))
            self.assertIn("2", r.stderr)

    def test_entree_introuvable(self):
        with tempfile.TemporaryDirectory() as d:
            r = self.lancer(str(Path(d) / "absent.srt"), str(Path(d) / "x.vtt"))
            self.assertEqual(r.returncode, 1)
            self.assertNotIn("Traceback", r.stderr)


if __name__ == "__main__":
    unittest.main()
