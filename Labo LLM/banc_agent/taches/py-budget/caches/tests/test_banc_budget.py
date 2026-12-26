"""Tests caches du banc : import de releves et rapport."""
import datetime
import tempfile
import unittest
from decimal import Decimal
from pathlib import Path

from budget.releves import Operation, fusionner, lire_releve, rapport_mensuel

EX = Path(__file__).resolve().parents[1] / "exemples"
D = datetime.date


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)

    def fichier(self, texte, encodage="utf-8", nom="r.csv"):
        p = Path(self.tmp.name) / nom
        p.write_bytes(texte.encode(encodage))
        return p

    def montants(self, ops):
        return [o.montant for o in ops]


class BanqueA(Base):
    def test_espace_insecable_dans_les_milliers(self):
        ops = lire_releve(self.fichier("Date;Libellé;Montant\n03/03/2026;VIR SALAIRE;2 150,00\n"))
        self.assertEqual(self.montants(ops), [Decimal("2150.00")])

    def test_espace_fine_insecable(self):
        ops = lire_releve(self.fichier("Date;Libellé;Montant\n03/03/2026;LOYER;-1 234,56\n"))
        self.assertEqual(self.montants(ops), [Decimal("-1234.56")])

    def test_point_comme_separateur_de_milliers(self):
        ops = lire_releve(self.fichier("Date;Libellé;Montant\n03/03/2026;VOITURE;-12.345,67\n"))
        self.assertEqual(self.montants(ops), [Decimal("-12345.67")])

    def test_montants_decimaux_exacts(self):
        ops = lire_releve(EX / "banque_a.csv")
        self.assertTrue(all(isinstance(m, Decimal) for m in self.montants(ops)))

    def test_bom_et_lignes_vides(self):
        ops = lire_releve(self.fichier("﻿Date;Libellé;Montant\r\n\r\n02/03/2026;CAFE;-1,20\r\n\r\n"))
        self.assertEqual([(o.date, o.libelle, o.montant) for o in ops], [(D(2026, 3, 2), "CAFE", Decimal("-1.20"))])


class BanqueB(Base):
    def test_exemple_fourni(self):
        ops = lire_releve(EX / "banque_b.csv")
        self.assertEqual([(o.date, o.libelle, o.montant) for o in ops], [
            (D(2026, 3, 2), "CB BOULANGERIE DU MARCHÉ", Decimal("-4.20")),
            (D(2026, 3, 3), "VIR SALAIRE MARS", Decimal("2150.00")),
            (D(2026, 3, 6), "CB FNAC; PARIS", Decimal("-1049.99")),
        ])

    def test_pied_de_page_ignore(self):
        texte = (EX / "banque_b.csv").read_bytes().decode("cp1252") + "\r\nSolde au 31/03/2026 : 2 299,98 €\r\nEdité le 01/04/2026\r\n"
        ops = lire_releve(self.fichier(texte, "cp1252"))
        self.assertEqual(len(ops), 3)

    def test_b_en_utf8(self):
        texte = "Compte\n\nDate;Date de valeur;Débit;Crédit;Libellé;Solde\n10/04/2026;09/04/2026;;12,00;REMBOURSEMENT;\n"
        ops = lire_releve(self.fichier(texte, "utf-8"))
        self.assertEqual([(o.date, o.montant) for o in ops], [(D(2026, 4, 10), Decimal("12.00"))])

    def test_format_inconnu(self):
        with self.assertRaises(ValueError):
            lire_releve(self.fichier("Jour,Quoi,Combien\n01/01/2026,X,1\n"))


class Fusion(Base):
    def op(self, j, lib, m):
        return Operation(D(2026, 3, j), lib, Decimal(m))

    def test_chevauchement(self):
        a, b, c, d = (self.op(i, "OP%d" % i, "-1.00") for i in range(1, 5))
        r = fusionner([a, b, c], [self.op(2, "OP2", "-1.00"), self.op(3, "OP3", "-1.00"), d])
        self.assertEqual([(o.date, o.libelle) for o in r], [(o.date, o.libelle) for o in (a, b, c, d)])

    def test_deux_cafes_identiques_le_meme_jour(self):
        cafe = lambda: self.op(5, "CB CAFE", "-1.50")
        self.assertEqual(len(fusionner([cafe()], [cafe(), cafe()])), 2)
        self.assertEqual(len(fusionner([cafe(), cafe()], [cafe(), cafe()])), 2)
        self.assertEqual(len(fusionner([], [cafe(), cafe()])), 2)

    def test_reimport_du_meme_fichier(self):
        ops = lire_releve(EX / "banque_b.csv")
        self.assertEqual(len(fusionner(ops, lire_releve(EX / "banque_b.csv"))), 3)

    def test_entrees_non_modifiees(self):
        a, b = [self.op(1, "A", "-1")], [self.op(2, "B", "-2")]
        fusionner(a, b)
        self.assertEqual((len(a), len(b)), (1, 1))


class Rapport(Base):
    def test_totaux_exacts_au_centime(self):
        ops = [Operation(D(2026, 3, 1 + i % 28), "CAFE", Decimal("-0.10")) for i in range(30)]
        ops.append(Operation(D(2026, 3, 1), "REMBOURSEMENT", Decimal("0.30")))
        r = rapport_mensuel(ops, [("cafe", "sorties")])["2026-03"]
        self.assertEqual(r["depenses"], Decimal("3.00"))
        self.assertEqual(r["revenus"], Decimal("0.30"))
        self.assertEqual(r["par_categorie"]["sorties"], Decimal("-3.00"))
        self.assertEqual(r["par_categorie"]["autre"], Decimal("0.30"))

    def test_rapport_a_partir_des_deux_banques(self):
        ops = fusionner(lire_releve(EX / "banque_a.csv"), lire_releve(EX / "banque_b.csv"))
        r = rapport_mensuel(ops, [("boulangerie", "courses"), ("salaire", "salaire")])["2026-03"]
        self.assertEqual(r["revenus"], Decimal("4300.00"))
        self.assertEqual(r["depenses"], Decimal("4.20") + Decimal("45.30") + Decimal("4.20") + Decimal("1049.99"))
        self.assertEqual(r["par_categorie"]["courses"], Decimal("-8.40"))

    def test_categorie_sans_casse_avec_accents(self):
        ops = lire_releve(EX / "banque_b.csv")
        r = rapport_mensuel(ops, [("marché", "courses")])["2026-03"]
        self.assertEqual(r["par_categorie"]["courses"], Decimal("-4.20"))


if __name__ == "__main__":
    unittest.main()
