"""Banc de relecture (Labo LLM/banc_relecture), sans modèle : projets, notation, et ce que le relecteur reçoit vraiment."""
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

RACINE = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(RACINE / "Labo LLM/banc_relecture"))
import banc
import projets


class Banc(unittest.TestCase):
    def test_projets_et_contexte(self):
        """Chaque bug croisé a sa preuve dans le contexte joint au lot."""
        preuves = {"remise": "taux est entre 0 et 1", "signature": 'rappel.py:7  envoyer(r["mail"]', "champ": '"total": sum(', "menage": "return ''"}
        with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
            tmp = Path(tmp).resolve()
            for nom in projets.PROJETS:
                base, tete, bugs = projets.construire(nom, tmp / nom)
                self.assertNotEqual(base, tete)
                self.assertEqual(bool(bugs), not nom.startswith("juste"), nom)
                if nom in preuves:
                    r = subprocess.run(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(banc.ICI / "plan.ps1"), "-Dossier", str(tmp / nom),
                                        "-Base", base, "-Tete", tete], capture_output=True, check=True, creationflags=subprocess.CREATE_NO_WINDOW)
                    texte = json.loads(r.stdout.decode("utf-8"))["lots"][0]["texte"]
                    self.assertIn(preuves[nom], texte.split("=== CONTEXTE : ")[1], nom)

    def test_notation(self):
        bugs = projets.PROJETS["champ"][2]
        k = lambda titre, fichier="page.py", sur=True: dict(titre=titre, fichier=fichier, probleme="", correction="", sur=sur)
        self.assertEqual(banc.noter([k("KeyError : montant"), k("Clé inexistante"), k("Division par zéro", sur=False)], bugs), (2, 1, 0))
        self.assertEqual(banc.noter([k("Division par zéro dans le total")], bugs), (1, 1, 0))      # un seul des deux bugs
        self.assertEqual(banc.noter([k("Nom mal choisi"), k("Peut-être lent", sur=False), k("KeyError", "autre.py")], bugs), (0, 0, 2))
        self.assertEqual(banc.noter([], []), (0, 0, 0))

    def test_reponse(self):
        self.assertEqual(banc.lire('Voici {"constats": []} puis ```json\n{ "constats": [{"titre": "a"}] }\n```'), [{"titre": "a"}])
        with self.assertRaises(ValueError):
            banc.lire("Aucun problème.")


if __name__ == "__main__":
    unittest.main()
