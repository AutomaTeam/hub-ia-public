import unittest

from telecommande import serveur


class Base(unittest.TestCase):
    def test_etat_hub(self):
        e = serveur.etat_hub()
        self.assertEqual(set(e), {"serveur", "modele", "heure"})


if __name__ == "__main__":
    unittest.main()
