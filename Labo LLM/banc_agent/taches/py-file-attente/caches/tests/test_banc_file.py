"""Tests caches du banc : file de telechargements sous concurrence."""
import threading
import time
import unittest

from telechargements.file import FileTelechargements


class Compteur:
    def __init__(self, duree=0.05):
        self.duree = duree
        self.verrou = threading.Lock()
        self.appels = []
        self.actifs = 0
        self.max_actifs = 0

    def __call__(self, url, annule):
        with self.verrou:
            self.appels.append(url)
            self.actifs += 1
            self.max_actifs = max(self.max_actifs, self.actifs)
        try:
            annule.wait(self.duree)
        finally:
            with self.verrou:
                self.actifs -= 1


class Base(unittest.TestCase):
    def file(self, telecharger, **kw):
        kw.setdefault("attente_essai", 0)
        f = FileTelechargements(telecharger, **kw)
        self.addCleanup(f.arreter)
        return f


class Doublons(Base):
    def test_ajouts_simultanes_de_la_meme_url(self):
        c = Compteur(0.2)
        f = self.file(c)
        ids, depart = [], threading.Barrier(20)

        def go():
            depart.wait()
            ids.append(f.ajouter("episode-1"))

        fils = [threading.Thread(target=go) for _ in range(20)]
        [x.start() for x in fils]
        [x.join(5) for x in fils]
        self.assertTrue(f.attendre(5))
        self.assertEqual(len(set(ids)), 1)
        self.assertEqual(c.appels, ["episode-1"])

    def test_url_finie_pas_retelechargee(self):
        c = Compteur(0)
        f = self.file(c)
        a = f.ajouter("x")
        self.assertTrue(f.attendre(5))
        self.assertEqual(f.ajouter("x"), a)
        self.assertTrue(f.attendre(5))
        self.assertEqual(c.appels, ["x"])


class Parallelisme(Base):
    def test_jamais_plus_que_le_maximum(self):
        c = Compteur(0.1)
        f = self.file(c, max_paralleles=3)
        depart = threading.Barrier(15)

        def go(i):
            depart.wait()
            f.ajouter("u%d" % i)

        fils = [threading.Thread(target=go, args=(i,)) for i in range(15)]
        [x.start() for x in fils]
        [x.join(5) for x in fils]
        self.assertTrue(f.attendre(10))
        self.assertEqual(len(c.appels), 15)
        self.assertLessEqual(c.max_actifs, 3)
        self.assertEqual(c.max_actifs, 3)


class Annulation(Base):
    def test_annuler_en_attente(self):
        c = Compteur(0.3)
        f = self.file(c, max_paralleles=1)
        a = f.ajouter("a")
        b = f.ajouter("b")
        self.assertTrue(f.annuler(b))
        self.assertTrue(f.attendre(5))
        self.assertEqual(f.etat(b), "annule")
        self.assertEqual(c.appels, ["a"])

    def test_annuler_en_cours_ne_bloque_pas(self):
        commence = threading.Event()

        def long(url, annule):
            commence.set()
            annule.wait(4)

        f = self.file(long)
        a = f.ajouter("film")
        self.assertTrue(commence.wait(3))
        debut = time.monotonic()
        self.assertTrue(f.annuler(a))
        self.assertTrue(f.attendre(3), "attendre() bloque apres une annulation")
        self.assertLess(time.monotonic() - debut, 2)
        time.sleep(0.1)
        self.assertEqual(f.etat(a), "annule")

    def test_annuler_un_fini_renvoie_faux(self):
        f = self.file(Compteur(0))
        a = f.ajouter("a")
        self.assertTrue(f.attendre(5))
        self.assertFalse(f.annuler(a))
        self.assertEqual(f.etat(a), "fini")

    def test_url_annulee_peut_repartir(self):
        c = Compteur(0.2)
        f = self.file(c, max_paralleles=1)
        f.ajouter("a")
        b = f.ajouter("b")
        f.annuler(b)
        self.assertTrue(f.attendre(5))
        self.assertEqual(f.ajouter("b"), b)
        self.assertTrue(f.attendre(5))
        self.assertEqual(f.etat(b), "fini")
        self.assertEqual(c.appels, ["a", "b"])


class Essais(Base):
    def test_reessaie_puis_reussit(self):
        appels = []

        def fragile(url, annule):
            appels.append(url)
            if len(appels) < 3:
                raise ConnectionError("reseau")

        f = self.file(fragile, essais=3)
        a = f.ajouter("a")
        self.assertTrue(f.attendre(5))
        self.assertEqual(f.etat(a), "fini")
        self.assertEqual(len(appels), 3)

    def test_abandonne_apres_les_essais_et_continue(self):
        appels = []

        def casse(url, annule):
            appels.append(url)
            if url == "mauvais":
                raise ValueError("404")

        f = self.file(casse, essais=3, max_paralleles=1)
        m = f.ajouter("mauvais")
        b = f.ajouter("bon")
        self.assertTrue(f.attendre(5))
        self.assertEqual((f.etat(m), f.etat(b)), ("erreur", "fini"))
        self.assertEqual(appels.count("mauvais"), 3)

    def test_url_en_erreur_peut_repartir(self):
        compte = {"n": 0}

        def une_fois_sur_quatre(url, annule):
            compte["n"] += 1
            if compte["n"] <= 2:
                raise OSError("coupure")

        f = self.file(une_fois_sur_quatre, essais=2)
        a = f.ajouter("a")
        self.assertTrue(f.attendre(5))
        self.assertEqual(f.etat(a), "erreur")
        self.assertEqual(f.ajouter("a"), a)
        self.assertTrue(f.attendre(5))
        self.assertEqual(f.etat(a), "fini")

    def test_attente_entre_essais(self):
        moments = []

        def fragile(url, annule):
            moments.append(time.monotonic())
            raise OSError("x")

        f = self.file(fragile, essais=2, attente_essai=0.3)
        f.ajouter("a")
        self.assertTrue(f.attendre(5))
        self.assertGreaterEqual(moments[1] - moments[0], 0.25)


class Fin(Base):
    def test_attendre_avec_delai(self):
        f = self.file(lambda url, annule: annule.wait(3))
        f.ajouter("lent")
        debut = time.monotonic()
        self.assertFalse(f.attendre(0.3))
        self.assertLess(time.monotonic() - debut, 1.5)

    def test_arreter_annule_les_en_cours(self):
        commence = threading.Event()
        vus = []

        def long(url, annule):
            commence.set()
            vus.append(annule.wait(4))

        f = FileTelechargements(long, attente_essai=0)
        a = f.ajouter("a")
        self.assertTrue(commence.wait(3))
        debut = time.monotonic()
        f.arreter()
        time.sleep(0.2)
        self.assertLess(time.monotonic() - debut, 3)
        self.assertEqual(vus, [True], "le telechargement en cours n'a pas recu l'annulation")
        self.assertEqual(f.etat(a), "annule")


if __name__ == "__main__":
    unittest.main()
