"""Tests caches du banc : rapport-sessions.ps1 (PowerShell 5.1)."""
import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

RACINE = Path(__file__).resolve().parents[1]
SCRIPT = RACINE / "rapport-sessions.ps1"


def evt(t, typ, contenu, sid="sess-1"):
    return {"type": typ, "timestamp": t, "sessionId": sid, "message": {"content": contenu}}


def outil(nom, **entree):
    return {"type": "tool_use", "name": nom, "input": entree}


def resultat(erreur=False):
    return {"type": "tool_result", "content": "x", "is_error": erreur}


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.donnees = self.tmp / "donnees"
        self.donnees.mkdir()

    def ecrire(self, nom, evenements, avant=b"", fin="\n", brut=None):
        p = self.donnees / nom
        p.parent.mkdir(parents=True, exist_ok=True)
        lignes = brut if brut is not None else [json.dumps(e, ensure_ascii=False) for e in evenements]
        p.write_bytes(avant + fin.join(lignes).encode("utf-8") + fin.encode())
        return p

    def lancer(self, *extra, dossier=None):
        return subprocess.run(["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(SCRIPT),
                               "-Dossier", str(dossier or self.donnees), *extra], capture_output=True, timeout=180)

    def json(self, *extra):
        sortie = self.tmp / "rapport.json"
        r = self.lancer("-Format", "Json", "-Sortie", str(sortie), *extra)
        self.assertEqual(r.returncode, 0, r.stderr.decode("cp850", "replace")[-800:])
        octets = sortie.read_bytes()
        self.assertFalse(octets.startswith(b"\xef\xbb\xbf"), "BOM UTF-8 dans la sortie")
        self.assertFalse(octets.startswith(b"\xff\xfe"), "sortie en UTF-16")
        return json.loads(octets.decode("utf-8"))

    def simple(self, nom="s1.jsonl", sid="sess-1", jour="10", heure="09"):
        t = lambda m: "2026-12-%sT%s:%s:00.000Z" % (jour, heure, m)
        return self.ecrire(nom, [
            evt(t("00"), "user", "Ajoute la section « Enfants »", sid),
            evt(t("01"), "assistant", [outil("Read", file_path="a.py")], sid),
            evt(t("02"), "user", [resultat()], sid),
            evt(t("03"), "assistant", [outil("Bash", command="python -m unittest")], sid),
            evt(t("10"), "assistant", [{"type": "text", "text": "Fini, été"}], sid),
        ])


class Format(Base):
    def test_une_session_en_json(self):
        self.simple()
        r = self.json()
        self.assertIsInstance(r["sessions"], list, "une seule session doit rester une liste")
        s = r["sessions"][0]
        self.assertEqual((s["id"], s["fichier"]), ("sess-1", "s1.jsonl"))
        self.assertEqual((s["debut"], s["fin"]), ("2026-12-10T09:00:00Z", "2026-12-10T09:10:00Z"))
        self.assertEqual(s["duree_min"], 10)
        self.assertEqual((s["messages_utilisateur"], s["messages_assistant"]), (1, 3))
        self.assertEqual(s["outils"], {"Read": 1, "Bash": 1})

    def test_accents_et_utf8_sans_bom(self):
        self.simple(nom="séance-été.jsonl", sid="séance-été")
        s = self.json()["sessions"][0]
        self.assertEqual((s["fichier"], s["id"]), ("séance-été.jsonl", "séance-été"))

    def test_texte_toujours_disponible(self):
        self.simple("a.jsonl", "a")
        self.simple("b.jsonl", "b", jour="11")
        r = self.lancer()
        self.assertEqual(r.returncode, 0)
        self.assertIn(b"Sessions : 2", r.stdout)

    def test_dossier_introuvable(self):
        r = self.lancer("-Format", "Json", dossier=self.tmp / "absent")
        self.assertEqual(r.returncode, 1)


class Lecture(Base):
    def test_plusieurs_outils_dans_un_message(self):
        self.ecrire("m.jsonl", [
            evt("2026-12-10T09:00:00Z", "user", "go"),
            evt("2026-12-10T09:01:00Z", "assistant", [{"type": "text", "text": "je lis"}, outil("Read", file_path="a"),
                                                      outil("Read", file_path="b"), outil("Grep", pattern="x")]),
        ])
        self.assertEqual(self.json()["sessions"][0]["outils"], {"Read": 2, "Grep": 1})

    def test_ligne_abimee_ignoree_et_comptee(self):
        bons = [json.dumps(evt("2026-12-10T09:00:00Z", "user", "go")), "{\"type\": \"assistant\", tronqu",
                json.dumps(evt("2026-12-10T09:05:00Z", "assistant", [outil("Bash", command="ls")]))]
        self.ecrire("x.jsonl", None, brut=bons)
        s = self.json()["sessions"][0]
        self.assertEqual(s["lignes_invalides"], 1)
        self.assertEqual((s["outils"], s["duree_min"]), ({"Bash": 1}, 5))

    def test_bom_et_crlf(self):
        self.ecrire("w.jsonl", [evt("2026-12-10T09:00:00Z", "user", "go"),
                                evt("2026-12-10T09:30:00Z", "assistant", [outil("Bash", command="dir")])],
                    avant=b"\xef\xbb\xbf", fin="\r\n")
        s = self.json()["sessions"][0]
        self.assertEqual((s["duree_min"], s["lignes_invalides"]), (30, 0))

    def test_sous_dossiers(self):
        self.simple("projet-a/s1.jsonl", "a")
        self.simple("projet-b/sous/s2.jsonl", "b", jour="12")
        self.assertEqual([s["id"] for s in self.json()["sessions"]], ["a", "b"])

    def test_fichiers_vides_ou_sans_rien_de_valide(self):
        self.simple()
        (self.donnees / "vide.jsonl").write_bytes(b"")
        self.ecrire("casse.jsonl", None, brut=["pas du json", "{toujours pas"])
        r = self.json()
        self.assertEqual([s["fichier"] for s in r["sessions"]], ["s1.jsonl"])

    def test_erreurs_d_outils(self):
        self.ecrire("e.jsonl", [evt("2026-12-10T09:00:00Z", "user", "go"),
                                evt("2026-12-10T09:01:00Z", "assistant", [outil("Bash", command="x")]),
                                evt("2026-12-10T09:02:00Z", "user", [resultat(True)]),
                                evt("2026-12-10T09:03:00Z", "assistant", [outil("Bash", command="y"), outil("Bash", command="z")]),
                                evt("2026-12-10T09:04:00Z", "user", [resultat(False), resultat(True)])])
        s = self.json()["sessions"][0]
        self.assertEqual((s["erreurs_outils"], s["messages_utilisateur"]), (2, 1))

    def test_lignes_dans_le_desordre(self):
        self.ecrire("d.jsonl", [evt("2026-12-10T09:05:00Z", "user", "b"), evt("2026-12-10T09:00:00Z", "user", "a"),
                                evt("2026-12-10T09:20:00Z", "assistant", [])])
        s = self.json()["sessions"][0]
        self.assertEqual((s["debut"], s["duree_min"]), ("2026-12-10T09:00:00Z", 20))


class Rapport(Base):
    def test_tri_par_debut_et_totaux(self):
        self.simple("z.jsonl", "premiere", jour="01")
        self.simple("a.jsonl", "seconde", jour="05")
        r = self.json()
        self.assertEqual([s["id"] for s in r["sessions"]], ["premiere", "seconde"])
        self.assertEqual(r["total"]["sessions"], 2)
        self.assertEqual(r["total"]["duree_min"], 20)
        self.assertEqual(r["total"]["outils"], {"Read": 2, "Bash": 2})

    def test_depuis(self):
        self.simple("a.jsonl", "ancienne", jour="01")
        self.simple("b.jsonl", "recente", jour="15")
        r = self.json("-Depuis", "2026-12-10")
        self.assertEqual([s["id"] for s in r["sessions"]], ["recente"])
        self.assertEqual(r["total"]["sessions"], 1)

    def test_top_commandes(self):
        cmds = ["python -m unittest"] * 4 + ["python  -m   unittest  "] * 2 + ["git status"] * 3 + ["ls"] * 3 + \
               ["a"] * 1 + ["b"] * 1 + ["c"] * 2
        evts = [evt("2026-12-10T09:00:00Z", "user", "go")] + \
               [evt("2026-12-10T09:%02d:00Z" % (i + 1), "assistant", [outil("Bash", command=c)]) for i, c in enumerate(cmds)]
        self.ecrire("t.jsonl", evts)
        top = self.json()["top_commandes"]
        self.assertEqual([(c["commande"], c["nombre"]) for c in top],
                         [("python -m unittest", 6), ("git status", 3), ("ls", 3), ("c", 2), ("a", 1)])


if __name__ == "__main__":
    unittest.main()
