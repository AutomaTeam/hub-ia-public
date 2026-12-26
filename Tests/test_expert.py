"""Valide les épreuves du profil Expert, sans lancer de modèle ni modifier les réglages."""
import json
import re
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
LAB = HERE.parent / "Labo LLM"


class Expert(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        sys.path.insert(0, str(LAB))
        cls.addClassCleanup(sys.path.remove, str(LAB))
        from labo import evaluators
        cls.ev = evaluators
        cls.refs = json.loads((HERE / "expert_references.json").read_text(encoding="utf-8"))
        cls.suites = {p.stem: json.loads(p.read_text(encoding="utf-8")) for p in (LAB / "suites").glob("expert_*.json")}

    def test_diagnostic(self):
        suite = json.loads((LAB / "suites/diagnostic_format.json").read_text(encoding="utf-8"))
        self.assertEqual(len(suite["tests"]), 5)
        for t in suite["tests"]:
            original = next(x for x in self.suites[t["source_suite"]]["tests"] if x["id"] == t["id"])
            self.assertEqual(t["prompt"], original["prompt"])
            self.assertEqual(t["eval"], original["eval"])

    def test_epreuves(self):
        self.assertEqual(len(self.suites), 8)
        self.assertEqual(set(self.suites), set(self.refs))
        self.assertEqual(sum(len(s["tests"]) for s in self.suites.values()), 63)
        for key, suite in self.suites.items():
            self.assertEqual(suite["id"], key)
            ids = [t["id"] for t in suite["tests"]]
            self.assertCountEqual(ids, list(self.refs[key]))
            for test in suite["tests"]:
                with self.subTest(suite=key, test=test["id"]):
                    self.assertTrue(test["prompt"].strip())
                    self.assertGreater(test.get("max_tokens", suite.get("max_tokens", 512)), 0)
                    ref = self.refs[key][test["id"]]
                    params = dict(tool_calls=ref["calls"]) if isinstance(ref, dict) else {}
                    out = ref["out"] if isinstance(ref, dict) else ref
                    with patch.object(self.ev.config, "load_settings", return_value={"run_code": True}):
                        score, detail = self.ev.evaluate(test["eval"], out, **params)
                        self.assertEqual(score, 1, detail)
                        blank, detail = self.ev.evaluate(test["eval"], "")
                        self.assertEqual(blank, 0, detail)
                        wrong, detail = self.ev.evaluate(test["eval"], "inexact")
                        self.assertLess(wrong, 1, detail)
                        self.assertNotIn("erreur du correcteur", detail)

    def test_registres(self):
        for test in self.suites["expert_contexte"]["tests"]:
            prompt = test["prompt"]
            if prompt.startswith("Registre"):
                keys = re.findall(r"B\d+", prompt.split("\n\n")[-1])
                values = {k: max((int(v), int(n)) for v,n in re.findall(
                    rf"^{k} v(\d+) OK (\d+)$", prompt, re.M))[1] for k in keys}
                expected = ",".join(sorted(values, key=values.get, reverse=True)) + "=" + str(sum(values.values()))
            else:
                order = re.search(r"Pour (C\d+)", prompt)[1]
                lot, qty = re.search(rf"^{order} (L\d+) (\d+)$", prompt, re.M).groups()
                product, discount = re.search(rf"^{lot} (P\d+) (\d+)$", prompt, re.M).groups()
                price = int(re.search(rf"^{product} (\d+)$", prompt, re.M)[1])
                from decimal import Decimal, ROUND_HALF_UP
                amount = (Decimal(price) * int(qty) * (100-int(discount))/100).quantize(1, rounding=ROUND_HALF_UP)
                expected = f"{product}/{amount}"
            self.assertEqual(expected, self.refs["expert_contexte"][test["id"]])
