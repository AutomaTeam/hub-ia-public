"""Vérifie les scripts Godot sans écrire dans les projets ni dans les réglages du Hub."""
import json
import os
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
LAB = HERE.parent / "Labo LLM"


class Godot(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        sys.path.insert(0, str(LAB))
        cls.addClassCleanup(sys.path.remove, str(LAB))
        from labo import godot_bench, practical
        cls.gd = godot_bench
        cls.practical = practical
        cls.suite = json.loads((LAB/"suites/godot_4.json").read_text(encoding="utf-8"))
        cls.refs = json.loads((HERE/"godot_references.json").read_text(encoding="utf-8"))

    def test_inventory(self):
        tests = self.suite["tests"]
        self.assertEqual(len(tests), 5)
        self.assertEqual({x["id"] for x in tests}, set(self.refs))
        for test in tests:
            self.assertNotIn("reference", test)
            self.assertEqual(len({case["label"] for case in test["eval"]["cases"]}),6)
            self.assertEqual(len(test["eval"]["cases"]),6)

    def test_numbers_are_not_booleans(self):
        self.assertTrue(self.gd._matches([1.0, False, "x"],[1, False, "x"]))
        self.assertFalse(self.gd._matches([1.0, False, "x"],[True, 0, "x"]))
        self.assertFalse(self.gd._matches([0], [False]))
        self.assertFalse(self.gd._matches(0.9,1))

    def test_no_tools_or_answers_sent(self):
        t = self.suite["tests"][0]
        source = "```gdscript\n"+self.refs[t["id"]]+"```"
        payload = {"messages":[{"role":"user","content":t["prompt"]}],"tools":["forbidden"]}
        row = dict(suite="godot_4")
        with patch.object(self.practical.engine, "chat",return_value=dict(text=source,tool_calls=[])), \
             patch.object(self.gd, "evaluate",side_effect=[(0,"format"),(1,"6/6")]) as evaluate:
            self.practical.run(row,t,"local",payload,"",5,lambda:False)
        self.assertEqual(payload,dict(messages=[{"role":"user","content":t["prompt"]}]))
        self.assertEqual(row["strict_cases"],0)
        self.assertEqual(row["functional_cases"],6)
        self.assertFalse(row["passed"])
        self.assertEqual(evaluate.call_args_list[1].args[0],self.refs[t["id"]].rstrip())

    def test_closing_fence_only(self):
        cases = self.suite["tests"][0]["eval"]["cases"]
        with patch.object(self.gd, "evaluate", return_value=(1, "6/6")) as evaluate:
            src = "extends Node\r\nvar n = 1"
            self.assertEqual(self.gd.diagnostic(src + "\r\n```", cases, 0)[0], 6)
            evaluate.assert_called_once_with(src, cases)
            for raw in (src, "Voici un script\n"+src+"\n```", src+"\n```\n```"):
                self.assertEqual(self.gd.diagnostic(raw, cases, 0), (0, ""))
            evaluate.assert_called_once()

    def test_setting_disabled(self):
        with patch.object(self.gd.programs.config,"load_settings",return_value={"run_code":False}), \
             patch.object(self.gd.programs,"_docker") as docker:
            with self.assertRaises(ValueError):
                self.gd.check()
            docker.assert_not_called()

    @unittest.skipUnless(os.environ.get("LABO_TEST_GODOT") == "1","Image Godot requise")
    def test_reference_scripts(self):
        with patch.object(self.gd.programs.config,"load_settings",return_value={"run_code":True}):
            for t in self.suite["tests"]:
                with self.subTest(script=t["id"]):
                    score, detail = self.gd.evaluate(self.refs[t["id"]], t["eval"]["cases"])
                    self.assertEqual(score,1,detail)

    @unittest.skipUnless(os.environ.get("LABO_TEST_GODOT") == "1","Image Godot requise")
    def test_faults(self):
        with patch.object(self.gd.programs.config,"load_settings",return_value={"run_code":True}):
            case = self.suite["tests"][0]["eval"]["cases"][:1]
            for source in ("extends Node\nfunc broken(", "extends CharacterBody2D\nfunc piloter(a,b,c):\n    return Vector2.ZERO",
                           "extends Node\nfunc _init():\n    while true:\n        pass"):
                self.assertEqual(self.gd.evaluate(source, case)[0],0)


if __name__ == "__main__":
    unittest.main()
