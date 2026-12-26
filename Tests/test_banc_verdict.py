"""Banc agent : une comparaison sur trop peu de passages, ou dans le bruit, ne doit pas designer de gagnant."""
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "Labo LLM" / "banc_agent"))
import banc  # noqa: E402


class Verdict(unittest.TestCase):
    def test_verdict(self):
        self.assertEqual(banc.verdict({"a": [1.0], "b": [0.0]}), "pas assez de passages")
        self.assertEqual(banc.verdict({"a": [1.0, 1.0, 1.0], "b": []}), "pas assez de passages")
        self.assertEqual(banc.verdict({"a": [0.4, 1.0, 1.0], "b": [0.5, 0.5, 0.5]}), "ecart dans le bruit")
        self.assertEqual(banc.verdict({"a": [0.6, 0.5, 0.6], "b": [0.9, 0.8, 1.0]}), "b meilleur")

    def test_reflexion_dans_les_reglages(self):
        """Le bloc env du fichier --settings passe avant l'environnement : le plafond doit etre dans les deux."""
        with tempfile.TemporaryDirectory() as d:
            f = Path(d) / "reglages.json"
            f.write_text(json.dumps({"env": {"MAX_THINKING_TOKENS": "4096", "X": "1"}, "hooks": {"Stop": []}}), encoding="utf-8")
            prep = {"env": {}, "args": ["--tools", "", "--settings", str(f), "--name", "x"]}
            banc.fixer_reflexion(prep, 0)
            r = json.loads(f.read_text(encoding="utf-8"))
            self.assertEqual(prep["env"]["MAX_THINKING_TOKENS"], "0")
            self.assertEqual(r["env"], {"MAX_THINKING_TOKENS": "0", "X": "1"})
            self.assertIn("hooks", r)


if __name__ == "__main__":
    unittest.main()
