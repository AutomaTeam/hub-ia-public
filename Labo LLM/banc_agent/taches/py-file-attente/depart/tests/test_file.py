import unittest

from telechargements.file import FileTelechargements


class Base(unittest.TestCase):
    def test_telecharge_tout(self):
        faits = []
        f = FileTelechargements(lambda url, annule: faits.append(url), attente_essai=0)
        ids = [f.ajouter("u%d" % i) for i in range(5)]
        self.assertTrue(f.attendre(5))
        self.assertEqual(sorted(faits), ["u%d" % i for i in range(5)])
        self.assertTrue(all(f.etat(i) == "fini" for i in ids))
        f.arreter()


if __name__ == "__main__":
    unittest.main()
