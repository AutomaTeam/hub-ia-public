"""Relecture et suivi sur disque temporaire, sans ouvrir de serveur ni de modèle."""
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "Qwen pour Claude/code-mode"), str(ROOT / "Labo LLM")]
import relecture_repos as scan
import repos_hub as watcher
from labo import suivi


class Relecture(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        base = Path(temp.name).resolve()
        self.folder = base / "Mon projet"
        self.folder.mkdir()
        self.dest = base / "rapport"
        self.source = self.folder / "jeu.py"
        self.source.write_text("def f(x=[]):\n    return 3/0\n", encoding="utf-8")
        budget = patch.object(watcher,"defer_background",return_value=False)
        budget.start()
        self.addCleanup(budget.stop)
        self.guard = Mock()
        self.guard.is_set.return_value = False
        file = base / "LaboLLM/suivi-projets.json"
        file.parent.mkdir()
        for ctx in (patch.object(scan, "LOCKS", base/"MiniAgents"),
                    patch.object(suivi, "FILE", file),
                    patch.object(suivi.conversations, "recent_dirs", return_value=[str(self.folder)])):
            ctx.start()
            self.addCleanup(ctx.stop)
        self.client = Mock()
        def request(method, route, body, headers):
            self.assertEqual((method, route), ("POST", "/api/workspace"))
            result = suivi.change(json.loads(body))
            self.client.getresponse.return_value.status = 200
            self.client.getresponse.return_value.read.return_value = json.dumps(result).encode()
        self.client.request.side_effect = request
        http = patch.object(scan.http.client, "HTTPConnection", return_value=self.client)
        http.start()
        self.addCleanup(http.stop)

    def run_scan(self):
        return scan.review(self.folder, self.dest, self.guard)

    def test_suivi_et_cache(self):
        original = self.source.read_bytes()
        result = self.run_scan()
        self.assertEqual((result["count"], result["pending"]), (2, 0))
        ident = suivi.key(self.folder)
        tasks = suivi.read()[ident]["tasks"]
        self.assertEqual(len(tasks), 2)
        self.assertTrue(all(t["state"] == "todo" and "jeu.py" in t["title"] for t in tasks))
        self.assertEqual(original, self.source.read_bytes())
        text = (self.dest / "rapport.txt").read_text(encoding="utf-8")
        self.assertIn("ligne 2", text)
        self.assertNotIn("return 3", text)
        suivi.change(dict(op="remove", id=ident, rev=2, taskId=tasks[0]["id"]))
        with patch.object(scan, "issues", side_effect=AssertionError):
            self.run_scan()
        self.assertEqual(len(suivi.read()[ident]["tasks"]), 1)
        self.source.write_text("x = 42")
        self.assertEqual(self.run_scan()["count"], 0)

    def test_reprise_et_absence_de_doublons(self):
        with patch.object(scan, "publish", side_effect=ConnectionRefusedError):
            self.assertEqual(self.run_scan()["pending"], 2)
        self.assertTrue((self.dest/"rapport.txt").exists())
        self.assertEqual(self.run_scan()["pending"], 0)
        (self.dest/"etat.json").unlink()
        self.run_scan()
        self.assertEqual(len(suivi.read()[suivi.key(self.folder)]["tasks"]), 2)

    def test_conflit_de_revision_et_regroupement(self):
        self.source.write_text("x = 4/0\ny = 1/0\n")
        ident = suivi.key(self.folder)
        suivi.change(dict(op="edit", id=ident, rev=0, goal="Objectif initial", notes=""))
        request = self.client.request.side_effect
        def conflict(*args):
            suivi.change(dict(op="edit", id=ident, rev=1, goal="Nouvel objectif", notes=""))
            request(*args)
        self.client.request.side_effect = conflict
        self.assertEqual(self.run_scan()["pending"], 1)
        self.client.request.side_effect = request
        self.assertEqual(self.run_scan()["pending"], 0)
        row = suivi.read()[ident]
        self.assertEqual(len(row["tasks"]), 1)
        self.assertEqual(row["goal"], "Nouvel objectif")

    def test_reprise_clavier_et_changement_de_projet(self):
        self.dest.mkdir()
        (self.dest/"autorise").touch()
        with patch.object(watcher, "kernel") as kernel, patch.object(watcher, "idle", return_value=0), \
                patch.object(watcher, "active", return_value=self.folder.parent):
            kernel.WaitForSingleObject.return_value = 258
            with self.assertRaises(scan.Interrupted):
                watcher.Rest(None, self.folder, self.dest).check()
            with patch.object(watcher, "idle", return_value=130), self.assertRaises(scan.Interrupted):
                watcher.Rest(None, self.folder, self.dest).check()

    def test_regles(self):
        for ext, text, expected in [
            ("py", "def (", "syntaxe"), ("py", "d = {1:2, 1:3}", "cle"),
            ("py", "try: f()\nexcept: pass", "except"),
            ("py", "assert (1, 2)", "assert"),
            ("py", "def f():\n return 1\n f()", "inaccessible"),
            ("ts", "if (x === NaN) {}", "nan"), ("gd", "  yield(timer)", "gd"),
            ("cs", "<<<<<<< a\nx\n=======\ny\n>>>>>>> b", "conflit")]:
            self.assertIn(expected, [rule for rule, _ in scan.issues("a."+ext, text, True)])
        self.assertFalse(list(scan.issues("x.gd", "yield(timer)", False)))
        self.assertFalse(list(scan.issues("x.py", "def f(x=None):\n return 0/1", False)))

    def test_interruption(self):
        self.guard.check.side_effect = [None, scan.Interrupted()]
        with self.assertRaises(scan.Interrupted):
            self.run_scan()
        self.assertFalse((self.dest/"rapport.txt").exists())
        self.assertFalse(suivi.FILE.exists())

    def test_garde_fous(self):
        self.assertFalse(watcher.enabled(self.folder, self.dest))
        self.dest.mkdir()
        (self.dest/"autorise").touch()
        self.assertTrue(watcher.enabled(self.folder, self.dest))
        (self.dest/"pause").touch()
        self.assertFalse(watcher.enabled(self.folder, self.dest))
        self.assertEqual(watcher.reason(120, 29, 6*1024**3), "")
        for when in [(119, 5, 5*1024**3), (140, 30, 5*1024**3), (130, 10, 1024**3)]:
            self.assertTrue(watcher.reason(*when))
        self.assertEqual(watcher.usage((10, 20), (85, 120)), 25)

    def test_automatique_et_pause(self):
        with patch.object(watcher, "kernel") as kernel, patch.object(watcher, "active", return_value=self.folder), \
                patch.object(watcher, "BASE", self.dest), patch.object(watcher, "PROJECTS", self.folder.parent), \
                patch.object(watcher, "times", side_effect=[(0,0), (90,100), (180,200), (270,300), (360,400)]), \
                patch.object(watcher, "free_memory", return_value=8*1024**3), patch.object(watcher, "idle", return_value=180), \
                patch.object(watcher, "lab_busy", return_value=False), patch.object(watcher, "qwen_busy", side_effect=[True,False]), \
                patch.object(watcher, "review", return_value={"pending":0}) as review:
            # Deux tours de surveillance avec vérification du processus avant chaque analyse.
            kernel.WaitForSingleObject.side_effect = [258,258,258,258,0]
            watcher.monitor(None)
            review.assert_called_once()


if __name__ == "__main__":
    unittest.main()
