"""Tests caches du banc : progression de lecture."""
import json
import os
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest.mock import patch

from progression import stockage
from progression.stockage import Progression

JOUR = 86400


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.d = Path(self.tmp.name)
        self.f = self.d / "progression.json"

    def v2(self):
        return json.loads(self.f.read_text(encoding="utf-8"))

    def fichiers(self):
        return sorted(p.name for p in self.d.iterdir())


class Migration(Base):
    def test_v1_migree_avec_copie(self):
        brut = json.dumps({"/film/1-a/": 120, "/serie/2-b/s1e1": 30.5})
        self.f.write_text(brut, encoding="utf-8")
        p = Progression.charger(self.f)
        self.assertEqual((p.position("/film/1-a/"), p.position("/serie/2-b/s1e1")), (120, 30.5))
        self.assertEqual((self.d / "progression.json.v1.bak").read_text(encoding="utf-8"), brut)
        p.sauver()
        d = self.v2()
        self.assertEqual(d["version"], 2)
        self.assertEqual(d["titres"]["/film/1-a/"], {"position": 120, "duree": 0, "maj": 0, "vu": False})

    def test_copie_jamais_ecrasee(self):
        (self.d / "progression.json.v1.bak").write_text("ORIGINAL", encoding="utf-8")
        self.f.write_text(json.dumps({"/film/1-a/": 5}), encoding="utf-8")
        Progression.charger(self.f)
        self.assertEqual((self.d / "progression.json.v1.bak").read_text(encoding="utf-8"), "ORIGINAL")

    def test_entrees_v1_invalides_ignorees(self):
        self.f.write_text(json.dumps({"/film/1-a/": 10, "/film/2-b/": "x", "/film/3-c/": -4, "/film/4-d/": None}), encoding="utf-8")
        p = Progression.charger(self.f)
        p.sauver()
        self.assertEqual(list(self.v2()["titres"]), ["/film/1-a/"])

    def test_v2_chargee_sans_copie(self):
        self.f.write_text(json.dumps({"version": 2, "titres": {"/film/1-a/": {"position": 7, "duree": 100, "maj": 5, "vu": False}}}), encoding="utf-8")
        p = Progression.charger(self.f)
        self.assertEqual(p.position("/film/1-a/"), 7)
        self.assertEqual(self.fichiers(), ["progression.json"])


class Corruption(Base):
    def verifier(self, contenu):
        self.f.write_text(contenu, encoding="utf-8")
        p = Progression.charger(self.f)
        self.assertEqual(p.position("/film/1-a/"), 0)
        copies = [n for n in self.fichiers() if n.startswith("progression.json.corrompu")]
        self.assertEqual(len(copies), 1, self.fichiers())
        self.assertEqual((self.d / copies[0]).read_text(encoding="utf-8"), contenu)
        p.maj("/film/1-a/", 3, 10, maintenant=time.time())
        p.sauver()
        self.assertEqual(self.v2()["titres"]["/film/1-a/"]["position"], 3)

    def test_json_invalide(self):
        self.verifier('{"/film/1-a/": 12')

    def test_structure_inattendue(self):
        self.verifier('[1, 2, 3]')


class Sauvegarde(Base):
    def test_ecriture_interrompue_garde_l_ancien_fichier(self):
        p = Progression.charger(self.f)
        p.maj("/film/1-a/", 50, 100, maintenant=time.time())
        p.sauver()
        avant = self.f.read_bytes()
        p.maj("/film/1-a/", 60, 100, maintenant=time.time())

        def panne(*a, **k):
            raise OSError("disque plein")

        with patch.object(stockage.json, "dump", panne), patch.object(stockage.json, "dumps", panne):
            with self.assertRaises(OSError):
                p.sauver()
        self.assertEqual(self.f.read_bytes(), avant)
        self.assertEqual(self.fichiers(), ["progression.json"], "fichier temporaire laisse")

    def test_remplacement_interrompu(self):
        p = Progression.charger(self.f)
        p.maj("/film/1-a/", 50, 100, maintenant=time.time())
        p.sauver()
        avant = self.f.read_bytes()
        p.maj("/film/1-a/", 70, 100, maintenant=time.time())
        with patch.object(stockage.os, "replace", side_effect=OSError("verrou")):
            try:
                p.sauver()
            except OSError:
                pass
        self.assertEqual(self.f.read_bytes(), avant)
        self.assertEqual(self.fichiers(), ["progression.json"], "fichier temporaire laisse")

    def test_purge_des_vieilles_entrees(self):
        maintenant = 2_000_000_000
        self.f.write_text(json.dumps({"/film/migre/": 10}), encoding="utf-8")
        p = Progression.charger(self.f)
        p.maj("/film/vieux/", 10, 100, maintenant=maintenant - 366 * JOUR)
        p.maj("/film/recent/", 10, 100, maintenant=maintenant - 10 * JOUR)
        with patch.object(stockage.time, "time", return_value=maintenant):
            p.sauver()
        self.assertEqual(sorted(self.v2()["titres"]), ["/film/migre/", "/film/recent/"])

    def test_acces_simultanes(self):
        p = Progression.charger(self.f)
        erreurs = []

        def joueur(i):
            try:
                for k in range(30):
                    p.maj("/film/%d/" % i, k, 100)
                    if k % 5 == 0:
                        p.sauver()
            except Exception as e:
                erreurs.append(repr(e))

        fils = [threading.Thread(target=joueur, args=(i,)) for i in range(6)]
        [f.start() for f in fils]
        [f.join(30) for f in fils]
        p.sauver()
        self.assertEqual(erreurs, [])
        self.assertEqual(len(self.v2()["titres"]), 6)


class Regles(Base):
    def test_position_bornee(self):
        p = Progression.charger(self.f)
        p.maj("/a/", -5, 100)
        self.assertEqual(p.position("/a/"), 0)
        p.maj("/a/", 150, 100)
        self.assertEqual(p.position("/a/"), 100)
        p.maj("/a/", 40, 100)
        p.maj("/a/", float("nan"), 100)
        p.maj("/a/", float("inf"), 100)
        self.assertEqual(p.position("/a/"), 40)

    def test_vu_a_90_pourcent_et_reste_vu(self):
        p = Progression.charger(self.f)
        p.maj("/a/", 89, 100)
        p.maj("/b/", 90, 100)
        self.assertEqual(p.vus(), ["/b/"])
        p.maj("/b/", 5, 100)
        p.maj("/c/", 3000, 0)
        self.assertEqual(p.vus(), ["/b/"])

    def test_en_cours_du_plus_recent(self):
        p = Progression.charger(self.f)
        p.maj("/a/", 10, 100, maintenant=100)
        p.maj("/b/", 10, 100, maintenant=300)
        p.maj("/c/", 95, 100, maintenant=400)
        p.maj("/d/", 0, 100, maintenant=500)
        p.maj("/e/", 10, 100, maintenant=200)
        self.assertEqual(p.en_cours(), ["/b/", "/e/", "/a/"])
        self.assertEqual(p.en_cours(2), ["/b/", "/e/"])

    def test_format_v2_ecrit(self):
        p = Progression.charger(self.f)
        t = int(time.time()) - 60
        p.maj("/film/1-a/", 30, 60, maintenant=t)
        p.sauver()
        self.assertEqual(self.v2(), {"version": 2, "titres": {"/film/1-a/": {"position": 30, "duree": 60, "maj": t, "vu": False}}})


if __name__ == "__main__":
    unittest.main()
