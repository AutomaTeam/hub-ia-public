"""Inventaire, limites et cohabitation des tâches avec Qwen. Tests locaux sans modèle."""
import os
from pathlib import Path
import tempfile
import time
import sys
import unittest
from unittest.mock import patch, Mock

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"Qwen pour Claude/code-mode"))
import cartographe
import mini_agents as agents
import relecture_repos as scan
import repos_hub as watcher


class Pilotage(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.src, self.dest = self.root/"Projet", self.root/"fiche"
        self.src.mkdir()
        self.dest.mkdir()
        self.guard = Mock()
        self.guard.is_set.return_value = False
        for p in (patch.object(agents, "LOCKS", self.root),patch.object(scan,"publish",return_value=True)):
            p.start()
            self.addCleanup(p.stop)

    def test_extensions(self):
        for name, line, expected in [
            ("jeu.gd", "func demarrer():", "demarrer"),
            ("jeu.gd", 'var scene = preload("res://nuit.tscn")', "res://nuit.tscn"),
            ("jeu.cs", "public override void Tour() {", "Tour"),
            ("jeu.ts", "export const calcul = (n) => n * 2", "calcul"),
            ("jeu.js", 'import { test } from "./tests"', "./tests"),
            ("jeu.ps1", "function Set-Exemple {", "Set-Exemple"),
            ("jeu.py", "from .core import run", ".core")]:
            self.assertIn(expected, [s[1] for s in cartographe.extract(name, line)])

    def test_index_et_cache(self):
        path = self.src/"module.py"
        path.write_text('import time\nclass Monde:\n def nuit(self): return "contenu non exporté"\n', encoding="utf-8")
        (self.src/".invisible.py").write_text("def cache(): pass")
        (self.src/"token.py").write_text("def cle(): pass")
        scan.review(self.src,self.dest,self.guard)
        index = self.dest/"carte.tsv"
        text = index.read_text(encoding="utf-8")
        self.assertIn("1\t2\t1\t.py",text)
        self.assertIn("fonction\tnuit\tmodule.py\t3",text)
        self.assertNotIn("contenu",text)
        with patch.object(cartographe,"extract",side_effect=AssertionError):
            scan.review(self.src,self.dest,self.guard)
        path.write_text("def jour(): pass")
        scan.review(self.src,self.dest,self.guard)
        self.assertNotIn("nuit",index.read_text())
        self.assertIn("jour",index.read_text())
        path.unlink()
        scan.review(self.src,self.dest,self.guard)
        self.assertNotIn("module.py",index.read_text())

    def test_independance_des_deux_options(self):
        (self.src/"module.py").write_text("def exemple(): return 1/0")
        for marker in ("pause","carte.on","autorise"):
            (self.dest/marker).touch()
        self.assertTrue(watcher.enabled(self.src,self.dest))
        scan.review(self.src,self.dest,self.guard)
        self.assertFalse((self.dest/"rapport.txt").exists())
        self.assertTrue((self.dest/"carte.tsv").exists())
        scan.publish.assert_not_called()
        (self.dest/"carte.off").touch()
        self.assertFalse(watcher.enabled(self.src,self.dest))
        (self.dest/"pause").unlink()
        with patch.object(cartographe,"extract",side_effect=AssertionError):
            scan.review(self.src,self.dest,self.guard)
        scan.publish.assert_called_once()

    def test_ressources(self):
        state = self.root/"ressources.txt"
        for mode in ("qwen","labo","pause","ram","gpu","charge","agents"):
            state.write_text(mode)
            self.assertTrue(agents.defer_background())
            signal = Mock(data={"source":"watch"})
            with patch.object(agents,"available",return_value=True), patch.object(agents.subprocess,"Popen") as run:
                with self.assertRaises(agents.Deferred):
                    agents.run("relecture","test", signal=signal)
                run.assert_not_called()
        os.utime(state,(time.time()-50,)*2)
        self.assertFalse(agents.defer_background())
        state.write_text("eco")
        self.assertFalse(agents.defer_background())
        self.assertEqual(agents.budget(),"eco")


if __name__ == "__main__":
    unittest.main()
