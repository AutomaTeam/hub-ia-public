"""Scénarios temporaires. Pas d’accès au modèle, au Labo ou aux sources de production."""
from datetime import datetime
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import patch
from Tests import test_corrections

import corrections as fixes
import historique as history
import inspection
import observatoire as obs
import relecture_repos as scan


class Observatoire(unittest.TestCase):
    setUp = test_corrections.Auto.setUp
    save = test_corrections.Auto.save
    apply = test_corrections.Auto.apply

    def review(self):
        with patch.object(scan, "publish", return_value=True):
            return scan.review(self.project, self.dest, self.guard)

    def correct(self):
        with patch.object(fixes,"complete",return_value=True):
            self.assertTrue(self.apply())
        self.tid=self.task["id"]
        self.args=(self.project,self.dest,self.tid,fixes.digest(self.file.read_bytes()))

    def test_scenes(self):
        scene=self.project/"game"
        scene.mkdir()
        (scene/"project.godot").write_text("config_version=5")
        (scene/"main.tscn").write_text("""[gd_scene format=3]
[ext_resource type="Script" path="res://player.gd" id="1_a"]
[ext_resource type="Texture2D" path="res://ok.png" id="2"]
[node name="Main" type="Node"]
script = ExtResource("1_a")
[node name="Button" type="Button" parent="."]
[connection signal="pressed" from="Button" to="." method="on_click"]
""")
        (scene/"ok.png").touch()
        gd=scene/"player.gd"
        gd.write_text("extends Node\nfunc on_click():\n    pass\n# load('res://missing.png')\n")
        self.assertFalse(self.review()["broken"])
        gd.write_text("extends Node\nvar icon = preload('res://gone.svg')\n")
        (scene/"ok.png").unlink()
        (scene/"data.tres").write_text('[gd_resource type="Resource"]\n[resource]\nx=SubResource("no")')
        state=self.review()
        self.assertEqual(len(state["broken"]),4,state["broken"])
        self.assertIn(str(Path("game/main.tscn")),state["risks"])
        with patch.object(inspection,"metadata",side_effect=AssertionError):
            again=self.review()
            self.assertEqual(again["risks"],state["risks"])
        self.assertEqual(len(fixes.read(self.dest/"agents.json")),1)

    def test_missing_node(self):
        data=inspection.metadata("a.tscn",'[node name="Root"]\n[connection signal="a" from="Ghost" to="." method="b"]',self.guard)
        self.assertIn("Ghost",str(data["errors"]))

    def test_risks(self):
        self.file.write_text("def nouveau():\n    return 1/0\n")
        x=self.review()["risks"]["source.py"]
        self.assertEqual((x["removed"],x["added"]),(["parse"],["zero"]))
        self.assertEqual(self.review()["risks"]["source.py"],x)
        self.file.write_bytes(self.orig)
        self.assertNotIn("parse",self.review()["risks"]["source.py"]["removed"])
        self.file.unlink()
        self.assertTrue(self.review()["risks"]["source.py"]["missing"])

    def test_report(self):
        when=datetime(2026,12,21,7,0)
        obs.save(self.dest/"passages.json",[dict(at=when.timestamp()-5,files=2,issues=4,godot=1,risks=1),
            dict(at=when.timestamp()+1,files=9,issues=4,godot=1,risks=1)])
        (self.dest/"matin.date").unlink(missing_ok=True)
        obs.morning(self.dest,when)
        self.assertIn("2 fichiers",(self.dest/"matin.txt").read_text(encoding="utf-8"))
        self.assertNotIn("9 fichiers",(self.dest/"matin.txt").read_text(encoding="utf-8"))
        obs.morning(self.dest,datetime(2026,12,22,6,59))
        self.assertEqual((self.dest/"matin.date").read_text(),"2026-12-21")

    @patch.object(fixes.mini_agents,"qwen_busy",return_value=False)
    def test_restore(self,busy):
        self.correct()
        self.assertIn("source.py",fixes.read(self.dest/"solutions.json"))
        self.assertIn("-    except Exception:",history.action(*self.args)["text"])
        result=history.action(*self.args,restore=True)
        self.assertFalse(result["ready"])
        self.assertEqual(self.file.read_bytes(),self.orig)
        self.assertFalse(fixes.read(self.dest/"solutions.json"))
        self.assertFalse(history.action(*self.args)["ready"])
        self.assertFalse(fixes.pending(self.project,self.dest))
        with self.assertRaises(ValueError):
            history.action(*self.args,restore=True)
        with patch.object(scan,"publish",return_value="a"*32):
            self.review()
        # Une nouvelle tâche sur les mêmes octets ne doit pas annuler le choix de l’utilisateur.
        fixes.process(self.project,self.dest,dict(self.task,id="a"*32),self.ref,self.guard)
        self.assertEqual(self.file.read_bytes(),self.orig)

    def test_source_modifiee(self):
        self.correct()
        self.file.write_bytes(b"custom = 1")
        self.assertFalse(history.action(*self.args)["ready"])
        with self.assertRaises(ValueError):
            history.action(*self.args,restore=True)
        self.assertEqual(self.file.read_bytes(),b"custom = 1")

    def test_corruption(self):
        self.correct()
        changed=self.file.read_bytes()
        next(self.dest.rglob("*.bak")).write_bytes(b"unexpected")
        with self.assertRaises(ValueError):
            history.action(*self.args,restore=True)
        self.assertEqual(changed,self.file.read_bytes())

    def test_contention(self):
        self.correct()
        with history.exclusive(self.dest),self.assertRaises(scan.Interrupted):
            history.action(*self.args,restore=True)
        with patch.object(fixes.mini_agents,"qwen_busy",return_value=True),self.assertRaises(ValueError):
            history.action(*self.args,restore=True)
        self.assertNotEqual(self.orig,self.file.read_bytes())

    def test_migration(self):
        self.correct()
        next(self.dest.rglob("*.apres")).unlink()
        (self.dest/"versions-v1").unlink()
        history.migrate(self.project,self.dest,self.guard)
        self.assertEqual(next(self.dest.rglob("*.apres")).read_bytes(),self.file.read_bytes())

    def test_priority(self):
        self.guard.check.side_effect=scan.Interrupted
        with patch.object(inspection,"inspect",side_effect=AssertionError), self.assertRaises(scan.Interrupted):
            self.review()

