"""Tests caches du banc : authentification de la telecommande."""
import http.client
import importlib
import inspect
import json
import tempfile
import threading
import unittest
from pathlib import Path
from unittest.mock import patch

import telecommande.serveur as module

MDP = "cheval-batterie-42"


class Horloge:
    def __init__(self):
        self.t = 1_800_000_000.0

    def __call__(self):
        return self.t


class Base(unittest.TestCase):
    def setUp(self):
        self.s = importlib.reload(module)
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.addCleanup(patch.stopall)
        self.cfg = Path(self.tmp.name) / "telecommande.json"
        patch.object(self.s, "CONFIG_FILE", str(self.cfg)).start()
        self.h = Horloge()
        patch.object(self.s, "maintenant", self.h).start()
        self.appels = []
        self.srv = self.s.creer_serveur(0, {"arreter_serveur": lambda: self.appels.append("arret")}, hote="127.0.0.1")
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()
        self.addCleanup(self.srv.server_close)
        self.addCleanup(self.srv.shutdown)

    def req(self, method, path, body=None, jeton=None, auth=None):
        c = http.client.HTTPConnection(*self.srv.server_address, timeout=15)
        h = {}
        if body is not None:
            h["Content-Type"] = "application/json"
        if jeton:
            h["Authorization"] = "Bearer " + jeton
        if auth is not None:
            h["Authorization"] = auth
        try:
            c.request(method, path, body=json.dumps(body) if body is not None else None, headers=h)
            r = c.getresponse()
            texte = r.read()
            try:
                return r.status, json.loads(texte)
            except ValueError:
                return r.status, None
        finally:
            c.close()

    def connexion(self, mdp=MDP):
        return self.req("POST", "/api/connexion", {"mot_de_passe": mdp})

    def jeton(self):
        s, j = self.connexion()
        self.assertEqual(s, 200, j)
        return j["jeton"]


class Stockage(Base):
    def test_pas_de_mot_de_passe_en_clair(self):
        self.s.definir_mot_de_passe(MDP)
        brut = self.cfg.read_text(encoding="utf-8")
        self.assertNotIn(MDP, brut)
        cfg = json.loads(brut)
        self.assertGreaterEqual(int(cfg["iterations"]), 100_000)
        self.assertGreaterEqual(len(bytes.fromhex(cfg["sel"])), 16)

    def test_sel_different_a_chaque_fois(self):
        self.s.definir_mot_de_passe(MDP)
        a = json.loads(self.cfg.read_text(encoding="utf-8"))
        self.s.definir_mot_de_passe(MDP)
        b = json.loads(self.cfg.read_text(encoding="utf-8"))
        self.assertNotEqual(a["sel"], b["sel"])
        self.assertNotEqual(a["hash"], b["hash"])

    def test_mot_de_passe_trop_court(self):
        with self.assertRaises(ValueError):
            self.s.definir_mot_de_passe("1234567")

    def test_comparaison_a_temps_constant(self):
        self.assertIn("compare_digest", inspect.getsource(self.s))


class Connexion(Base):
    def setUp(self):
        super().setUp()
        self.s.definir_mot_de_passe(MDP)

    def test_bon_mot_de_passe(self):
        s, j = self.connexion()
        self.assertEqual(s, 200)
        self.assertGreaterEqual(len(j["jeton"]), 32)
        self.assertEqual(j["expire_dans"], 3600)

    def test_jetons_imprevisibles(self):
        self.assertNotEqual(self.jeton(), self.jeton())

    def test_mauvais_mot_de_passe(self):
        for mdp in ("faux-mot-de-passe", "", None, 12345678):
            with self.subTest(mdp=mdp):
                s, j = self.connexion(mdp)
                self.assertEqual(s, 401)
                self.assertNotIn("jeton", j or {})

    def test_routes_protegees(self):
        self.assertEqual(self.req("GET", "/api/etat")[0], 401)
        self.assertEqual(self.req("GET", "/api/etat", jeton="0" * 64)[0], 401)
        self.assertEqual(self.req("GET", "/api/etat", auth="Basic " + self.jeton())[0], 401)
        self.assertEqual(self.req("POST", "/api/action", {"action": "arreter_serveur"})[0], 401)
        self.assertEqual(self.appels, [])

    def test_routes_avec_jeton(self):
        j = self.jeton()
        s, e = self.req("GET", "/api/etat", jeton=j)
        self.assertEqual(s, 200)
        self.assertIn("modele", e)
        self.assertEqual(self.req("POST", "/api/action", {"action": "arreter_serveur"}, jeton=j)[0], 200)
        self.assertEqual(self.appels, ["arret"])

    def test_expiration_apres_une_heure(self):
        j = self.jeton()
        self.h.t += 3599
        self.assertEqual(self.req("GET", "/api/etat", jeton=j)[0], 200)
        self.h.t += 2
        self.assertEqual(self.req("GET", "/api/etat", jeton=j)[0], 401)

    def test_deconnexion(self):
        j = self.jeton()
        autre = self.jeton()
        self.assertEqual(self.req("POST", "/api/deconnexion", {}, jeton=j)[0], 200)
        self.assertEqual(self.req("GET", "/api/etat", jeton=j)[0], 401)
        self.assertEqual(self.req("GET", "/api/etat", jeton=autre)[0], 200)

    def test_changer_le_mot_de_passe_deconnecte_tout(self):
        j = self.jeton()
        self.s.definir_mot_de_passe("nouveau-mot-de-passe")
        self.assertEqual(self.req("GET", "/api/etat", jeton=j)[0], 401)
        self.assertEqual(self.connexion()[0], 401)
        self.assertEqual(self.connexion("nouveau-mot-de-passe")[0], 200)


class SansMotDePasse(Base):
    def test_aucune_connexion_possible(self):
        s, _ = self.connexion("")
        self.assertIn(s, (401, 403))
        s, _ = self.connexion(MDP)
        self.assertIn(s, (401, 403))
        self.assertEqual(self.req("GET", "/api/etat")[0], 401)


class ForceBrute(Base):
    def setUp(self):
        super().setUp()
        self.s.definir_mot_de_passe(MDP)

    def rater(self, n):
        for _ in range(n):
            self.assertEqual(self.connexion("mauvais-mot")[0], 401)

    def test_blocage_apres_5_echecs_meme_avec_le_bon(self):
        self.rater(5)
        s, _ = self.connexion()
        self.assertEqual(s, 429)
        self.h.t += 61
        self.assertEqual(self.connexion()[0], 200)

    def test_quatre_echecs_ne_bloquent_pas(self):
        self.rater(4)
        self.assertEqual(self.connexion()[0], 200)

    def test_succes_remet_le_compteur_a_zero(self):
        self.rater(4)
        self.assertEqual(self.connexion()[0], 200)
        self.rater(4)
        self.assertEqual(self.connexion()[0], 200)

    def test_blocage_double_a_chaque_serie(self):
        self.rater(5)
        self.h.t += 61
        self.rater(5)
        self.h.t += 61
        self.assertEqual(self.connexion()[0], 429)
        self.h.t += 60
        self.assertEqual(self.connexion()[0], 200)


if __name__ == "__main__":
    unittest.main()
