import datetime
import unittest
from pathlib import Path

from budget.releves import lire_releve, rapport_mensuel

EX = Path(__file__).resolve().parents[1] / "exemples"


class Base(unittest.TestCase):
    def test_banque_a_petits_montants(self):
        ops = lire_releve(EX / "banque_a.csv")
        self.assertEqual(ops[0].date, datetime.date(2026, 3, 2))
        self.assertEqual(ops[0].libelle, "CB BOULANGERIE")
        self.assertEqual(float(ops[0].montant), -4.2)

    def test_rapport_categories(self):
        ops = lire_releve(EX / "banque_a.csv")
        r = rapport_mensuel(ops, [("boulang", "courses"), ("carrefour", "courses")])
        self.assertEqual(float(r["2026-03"]["par_categorie"]["courses"]), -49.5)


if __name__ == "__main__":
    unittest.main()
