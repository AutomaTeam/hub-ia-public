"""Tests isolés du traitement des tâches, sans écrire dans les projets réels."""
from pathlib import Path
import tempfile
import json
import sys
import unittest
from unittest.mock import patch, Mock

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"Qwen pour Claude/code-mode"))
import corrections as f
import relecture_repos as r
import repos_hub as w
import reveil


class Auto(unittest.TestCase):
    def setUp(self):
        temp=tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        base=Path(temp.name).resolve()
        self.project=base/"projet"
        self.project.mkdir()
        self.file=self.project/"source.py"
        self.orig=b"def parse(s):\r\n    try:\r\n        return int(s)\r\n    except Exception:\r\n        pass\r\n"
        self.file.write_bytes(self.orig)
        self.guard=Mock()
        self.guard.is_set.return_value=False
        ident=r.project_id(self.project)
        self.dest=base/"relecture"/ident
        self.dest.mkdir(parents=True)
        for obj,key,value in [(f,"OFF",base/"off"), (f,"SUIVI",base/"suivi.json"), (reveil,"BASE",base/"relecture"),
                              (reveil,"LOCKS",base), (w,"PROJECTS",base)]:
            p=patch.object(obj,key,value)
            p.start()
            self.addCleanup(p.stop)
        self.task=dict(id="1"*32,title=r.reference("source.py",4,"except")[1],state="todo")
        self.records={ident:dict(dossier=str(self.project),tasks=[self.task],rev=1)}
        self.save()
        with patch.object(r,"publish",return_value=self.task["id"]):
            r.review(self.project,self.dest,self.guard)
        self.ref=f.read(self.dest/"agents.json")[self.task["id"]]

    def save(self):
        f.SUIVI.write_text(json.dumps(self.records))

    def apply(self):
        return f.process(self.project,self.dest,self.task,self.ref,self.guard)

    def test_sauvegarde_et_cloture(self):
        with patch.object(f,"complete",return_value=True):
            self.assertTrue(self.apply())
        self.assertIn(b"except (ValueError, TypeError, OverflowError)",self.file.read_bytes())
        self.assertNotIn(b"\n",self.file.read_bytes().replace(b"\r\n",b""))
        self.assertEqual(next(self.dest.rglob("*.bak")).read_bytes(),self.orig)
        self.assertFalse(f.pending(self.project,self.dest))

    def test_rollback(self):
        old=f.verify
        def fail(*args):
            if self.file.read_bytes()!=self.orig: raise ValueError()
            old(*args)
        with patch.object(f,"verify",side_effect=fail),patch.object(f,"complete") as done:
            self.apply()
            done.assert_not_called()
        self.assertEqual(self.file.read_bytes(),self.orig)
        self.assertIn("restaurée",(self.dest/"journal.txt").read_text(encoding="utf-8"))

    def test_pas_de_taches_manuelles(self):
        self.assertTrue(list(reveil.work()))
        self.task["id"]="a"*32
        self.save()
        self.assertFalse(list(reveil.work()))

    def test_reveil_pause(self):
        f.OFF.touch()
        self.assertFalse(list(reveil.work()))
        self.assertFalse(reveil.awake())

    def test_modification_concurrente(self):
        def change():
            self.file.write_bytes(b"edited")
        self.guard.check.reset_mock()
        self.guard.check.side_effect=lambda: change() if self.guard.check.call_count==3 else None
        with patch.object(f,"complete") as done:
            with self.assertRaises(r.Interrupted):
                self.apply()
            done.assert_not_called()
        self.assertEqual(self.file.read_bytes(),b"edited")

    def test_reprise_sans_recriture(self):
        with patch.object(f,"complete",return_value=False):
            self.assertFalse(self.apply())
        stamp=self.file.stat().st_mtime_ns
        with patch.object(f,"complete",return_value=True):
            self.assertTrue(self.apply())
        self.assertEqual(stamp,self.file.stat().st_mtime_ns)

    def test_hors_projet(self):
        for name in ("../source.py","C:\\temp\\test.py","secrets.py","x.py:read.py"):
            with self.assertRaises(ValueError):
                f.source(self.project,name)

    def test_incertain(self):
        self.assertIsNone(f.candidate("try:\n    run()\nexcept Exception:\n    pass","except",[3]))

    def test_assert(self):
        old="assert (len(x) > 1, 'taille')"
        new=f.candidate(old,"assert",[1])
        f.verify("m.py",old,new,"assert")
        self.assertIn("assert (len(x) > 1),",new)

if __name__=="__main__":
    unittest.main()
