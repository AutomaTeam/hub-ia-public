import tempfile
import unittest
from pathlib import Path

from progression.stockage import Progression


class Base(unittest.TestCase):
    def test_aller_retour(self):
        with tempfile.TemporaryDirectory() as d:
            f = Path(d) / "progression.json"
            p = Progression.charger(f)
            p.maj("/film/1-a/", 120, 5400)
            p.sauver()
            self.assertEqual(Progression.charger(f).position("/film/1-a/"), 120)


if __name__ == "__main__":
    unittest.main()
