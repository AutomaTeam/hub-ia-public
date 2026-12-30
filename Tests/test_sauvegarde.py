"""Sauvegarde du hub sur un faux HUB IA temporaire : contenu, secrets, base ouverte, restauration, echec propre."""
import json
import re
import sqlite3
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "Qwen pour Claude"))
import sauvegarde  # noqa: E402


def ecrire(f, texte="x"):
    f.parent.mkdir(parents=True, exist_ok=True)
    f.write_text(texte, encoding="utf-8")


class Sauvegarde(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="hub-sauv-", ignore_cleanup_errors=True)
        self.addCleanup(self.tmp.cleanup)
        t = Path(self.tmp.name)
        self.racine, self.config, self.dest = t / "HUB IA", t / "config", t / "dest"
        ecrire(self.racine / "Qwen pour Claude" / "programme.ps1", "avant")
        ecrire(self.racine / ".gitignore", "Données/\n")
        for a in (["init", "-q", "-b", "main"], ["add", "-A"], ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "un"]):
            subprocess.run(["git", "-C", str(self.racine), *a], check=True, capture_output=True)
        ecrire(self.racine / "Qwen pour Claude" / "programme.ps1", "pas encore commité")
        labo = self.racine / "Données" / "LaboLLM"
        ecrire(labo / "reglages.json", json.dumps({"remote_code": "SECRETCODE", "hf_token": "SECRETHF", "judge": {"api_key": "SECRETJUGE"}, "threads": 10}))
        ecrire(labo / "suivi-projets.json", "{}")
        ecrire(labo / "fenetre" / "Cookies.json", "SECRETCOOKIE")
        self.db = sqlite3.connect(labo / "labo.db")          # reste ouverte, comme quand le Labo tourne
        self.addCleanup(self.db.close)
        self.db.execute("pragma journal_mode=wal")
        self.db.execute("create table runs(id)")
        self.db.executemany("insert into runs values(?)", [(i,) for i in range(42)])
        self.db.commit()
        hf = self.racine / "Données" / "GodotLocalAI" / "HuggingFace" / "qwen"
        ecrire(hf / "qwen.gguf", "poids")
        ecrire(hf / "installed.json", json.dumps({"Repo": "org/qwen"}))
        ecrire(self.config / "hub.json", "{}")
        ecrire(self.config / "projects" / "C--Projet" / "abc.jsonl", "{}")
        essai = re.sub(r"[^A-Za-z0-9]", "-", tempfile.gettempdir()) + "-banc-agent-x"
        ecrire(self.config / "projects" / essai / "def.jsonl", "{}")
        ecrire(self.config / "cache-conversations" / "gros.bin", "cache")

    def test_contenu_et_restauration(self):
        r = sauvegarde.sauvegarder(self.racine, self.config, self.dest)
        self.assertTrue(r["ok"])
        self.assertEqual((r["conversations"], r["modeles"], r["avis"]), (1, 1, []))
        self.assertTrue(r["meme_disque"])
        self.assertEqual([p.name for p in self.dest.iterdir()], [Path(r["fichier"]).name])
        t = Path(self.tmp.name) / "restaure"
        with zipfile.ZipFile(r["fichier"]) as z:
            noms = z.namelist()
            for n in noms:
                self.assertNotIn(b"SECRET", z.read(n), n)
            z.extractall(t)
        self.assertFalse([n for n in noms if n.endswith((".gguf", ".bin", "-wal")) or "banc-agent-x" in n or "fenetre" in n])
        self.assertEqual((t / "Programme/Qwen pour Claude/programme.ps1").read_text(encoding="utf-8"), "pas encore commité")
        self.assertEqual(json.loads((t / "Données/LaboLLM/reglages.json").read_text(encoding="utf-8"))["threads"], 10)
        self.assertEqual(json.loads((t / "modeles.json").read_text(encoding="utf-8"))[0]["source"]["Repo"], "org/qwen")
        self.assertTrue((t / "Discussions Qwen/projects/C--Projet/abc.jsonl").exists())
        c = sqlite3.connect(t / "Données/LaboLLM/labo.db")
        self.assertEqual(c.execute("select count(*) from runs").fetchone()[0], 42)
        c.close()
        subprocess.run(["git", "clone", "-q", "-b", "main", str(t / "historique.bundle"), str(t / "clone")], check=True, capture_output=True)
        self.assertEqual((t / "clone/Qwen pour Claude/programme.ps1").read_text(encoding="utf-8"), "avant")
        # les originaux n'ont pas bouge
        self.assertIn("SECRETCODE", (self.racine / "Données/LaboLLM/reglages.json").read_text(encoding="utf-8"))

    def test_restauration_a_l_essai(self):
        """Une archive qui ne se restaure pas n'est jamais gardee."""
        r = sauvegarde.sauvegarder(self.racine, self.config, self.dest)
        self.assertTrue(r["restauree"])
        with zipfile.ZipFile(r["fichier"]) as z:
            n = len(z.namelist())
        self.assertEqual(sauvegarde.essayer(r["fichier"], n), "")
        with self.assertRaisesRegex(RuntimeError, "manquants"):
            sauvegarde.essayer(r["fichier"], n + 1)
        for nom, contenu, motif in (("historique.bundle", b"pas un bundle", "historique"), ("Données/LaboLLM/labo.db", b"SQLite format 3\0" + b"x" * 4096, None)):
            abime = Path(self.tmp.name) / "abime.zip"
            with zipfile.ZipFile(r["fichier"]) as z, zipfile.ZipFile(abime, "w") as a:
                for i in z.namelist():
                    a.writestr(i, contenu if i == nom else z.read(i))
            with self.assertRaisesRegex(Exception, motif or "."):
                sauvegarde.essayer(abime, n)
        with patch.object(sauvegarde, "essayer", side_effect=RuntimeError("panne provoquee")), self.assertRaisesRegex(RuntimeError, "provoquee"):
            sauvegarde.sauvegarder(self.racine, self.config, self.dest)
        self.assertEqual(len(list(self.dest.iterdir())), 1)

    def test_automatiques_limitees(self):
        """Seules les vieilles sauvegardes automatiques partent."""
        self.dest.mkdir()
        manuelle = self.dest / "Hub IA 2025-01-01 10h00m00.zip"
        autres = [manuelle, self.dest / "photos.zip"]
        vieilles = [self.dest / f"Hub IA 2025-02-{j:02d} 10h00m00 (auto).zip" for j in range(1, 10)]
        for f in autres + vieilles:
            f.write_bytes(b"x")
        r = sauvegarde.sauvegarder(self.racine, self.config, self.dest, auto=True)
        self.assertTrue(r["fichier"].endswith("(auto).zip"))
        self.assertEqual({p.name for p in self.dest.iterdir()}, {p.name for p in autres + vieilles[2:]} | {Path(r["fichier"]).name})

    def test_echec_propre(self):
        ecrire(self.racine / "Données" / "LaboLLM" / "reglages.json", "{ illisible")
        sortie = Path(self.tmp.name) / "r.json"
        p = subprocess.run([sys.executable, "-B", sauvegarde.__file__, "--racine", str(self.racine), "--config", str(self.config),
                            "--destination", str(self.dest), "--sortie", str(sortie)], capture_output=True)
        self.assertEqual(p.returncode, 1)
        self.assertFalse(json.loads(sortie.read_text(encoding="utf-8"))["ok"])
        self.assertEqual(list(self.dest.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
