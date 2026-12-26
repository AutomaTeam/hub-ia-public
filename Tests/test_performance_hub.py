"""Vérifications sur données éphémères, sans appel au serveur de production."""
import tempfile
from pathlib import Path
import unittest
from unittest.mock import patch, Mock
from Tests import test_corrections
import corrections as fixes
import mini_agents
import bac_validation
import performance_hub as perf
import relecture_repos as scan


class Performance(unittest.TestCase):
    setUp = test_corrections.Auto.setUp
    save = test_corrections.Auto.save
    apply = test_corrections.Auto.apply

    def review(self):
        with patch.object(scan, "publish", return_value=True):
            return scan.review(self.project, self.dest, self.guard)

    def test_graph(self):
        for name, body in [
            ("world/project.godot","config_version=5"),
            ("world/base.gd","extends Node"),
            ("world/level.gd",'extends "res://base.gd"'),
            ("world/menu.tscn",'[ext_resource path="res://level.gd" id="1"]\n[node name="Main"]\nscript=ExtResource("1")'),
            ("app.py","from model import load"),
            ("model.py","def load(): pass"),
            ("x.js","import { update } from './y'"),
            ("y.js","import './x.js'"),
            ("lib/a.ts","import '../x.js'")]:
            file=self.project/name
            file.parent.mkdir(parents=True,exist_ok=True)
            file.write_text(body)
        self.review()
        data=(self.dest/"carte.tsv").read_text(encoding="utf-8").replace("\\","/")
        for edge in ["world/base.gd\tworld/level.gd", "world/level.gd\tworld/menu.tscn",
                     "model.py\tapp.py", "x.js\ty.js", "y.js\tx.js", "x.js\tlib/a.ts"]:
            self.assertIn("lien\t"+edge,data)
        with patch.object(perf, "graph_index",side_effect=AssertionError):
            self.review()
        (self.project/"model.py").unlink()
        self.review()
        self.assertNotIn("lien\tmodel.py",(self.dest/"carte.tsv").read_text(encoding="utf-8"))

    def test_godot(self):
        file=self.project/"cost.gd"
        file.write_text('''extends Node
func _process(delta):
    var sprite = load("res://sprite.png")
    # FileAccess.open()
    print("ResourceLoader.load()")
    var label = preload("res://s.tscn")
    find_children("*")
func _physics_process(delta):
    var actor = scene.instantiate()
func _ready():
    var icon = load("res://icon.png")
''')
        (self.project/"unused.tres").write_text('[ext_resource path="res://art.png" id="u1"]')
        src=file.read_bytes()
        result=self.review()
        self.assertEqual([x[1] for x in result["files"]["cost.gd"]["scene"]["costs"]], ["load","search","spawn"])
        self.assertEqual((self.dest/"optimisation.count").read_text(),"4")
        self.assertEqual(src,file.read_bytes())
        file.write_text("extends Node\nfunc _process(delta):\n    pass")
        self.review()
        self.assertEqual((self.dest/"optimisation.count").read_text(),"1")

    def test_sandbox_block(self):
        with patch.object(fixes,"candidate",return_value="assert 42\n"),patch.object(fixes,"replace") as replace:
            self.apply()
            replace.assert_not_called()
        self.assertEqual(self.file.read_bytes(), self.orig)
        self.assertIn("Bloqué",(self.dest/"validation.txt").read_text(encoding="utf-8"))

    def test_copy_no_execution(self):
        with tempfile.TemporaryDirectory() as temp:
            path=Path(temp)/"touched"
            body=f"open({str(path)!r},'w')\n"
            with patch.object(bac_validation.tempfile,"tempdir",temp):
                def verify(old,new):
                    self.assertEqual(len(list(Path(temp).rglob("*.py"))),2)
                    self.assertEqual(self.file.read_bytes(), self.orig)
                result=bac_validation.check(self.dest,"m.py",b"# old\n",body,verify,self.guard)
                self.assertEqual(result,body.encode())
                self.assertFalse(path.exists())
                self.assertEqual(list(Path(temp).iterdir()),[])

    def test_declaration_change(self):
        with self.assertRaises(ValueError):
            bac_validation.check(self.dest,"a.js",b"function start() {}", "function end() {}",Mock(),self.guard)

    def test_pause(self):
        with patch.object(mini_agents,"budget",return_value="ralenti"):
            self.assertTrue(mini_agents.defer_background())
        self.guard.is_set.side_effect=scan.Interrupted
        with self.assertRaises(scan.Interrupted):
            bac_validation.check(self.dest,"m.py",self.orig,"x=1",Mock(),self.guard)
        self.assertFalse((self.dest/"validation.txt").exists())

