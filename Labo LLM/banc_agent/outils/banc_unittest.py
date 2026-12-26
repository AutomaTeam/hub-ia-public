"""Lance les tests unittest d'un dossier et ecrit une ligne par test au format du banc agent :
    BANC OK <id>
    BANC KO <id> :: <raison>
Usage : python -B banc_unittest.py <racine du projet> [sous-dossier des tests=tests] [motif=test_*.py]
Les tests caches du banc sont dans des fichiers test_banc_*.py : le banc les distingue des tests du projet."""
import os
import sys
import unittest

racine = os.path.abspath(sys.argv[1])
sous = sys.argv[2] if len(sys.argv) > 2 else "tests"
motif = sys.argv[3] if len(sys.argv) > 3 else "test_*.py"
dossier = os.path.join(racine, sous)
os.chdir(racine)
for p in (dossier, racine):
    if p not in sys.path:
        sys.path.insert(0, p)


def nom(test):
    return test.id().replace("\n", " ")


def raison(err):
    texte = str(err[1]).strip().splitlines()
    return (texte[-1] if texte else err[0].__name__)[:300]


class Resultat(unittest.TestResult):
    def __init__(self):
        super().__init__()
        self.lignes = {}

    def _ko(self, test, msg):
        self.lignes[nom(test)] = "BANC KO %s :: %s" % (nom(test), msg)

    def addSuccess(self, test):
        self.lignes.setdefault(nom(test), "BANC OK %s" % nom(test))

    def addFailure(self, test, err):
        self._ko(test, "echec : " + raison(err))

    def addError(self, test, err):
        self._ko(test, "erreur %s : %s" % (err[0].__name__, raison(err)))

    def addSubTest(self, test, subtest, err):
        if err is not None:
            self._ko(test, "sous-test %s : %s" % (subtest._subDescription(), raison(err)))

    def addSkip(self, test, reason):
        self._ko(test, "ignore : " + str(reason)[:200])

    def addExpectedFailure(self, test, err):
        self.lignes.setdefault(nom(test), "BANC OK %s" % nom(test))

    def addUnexpectedSuccess(self, test):
        self._ko(test, "succes inattendu")


suite = unittest.defaultTestLoader.discover(dossier, pattern=motif, top_level_dir=dossier)
res = Resultat()
suite.run(res)
sys.stdout.flush()
print("\n".join(res.lignes.values()), flush=True)
print("BANC FIN %d tests" % len(res.lignes), flush=True)
