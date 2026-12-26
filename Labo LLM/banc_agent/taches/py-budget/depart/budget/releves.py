"""Import des releves bancaires (CSV) et rapport mensuel.

Operation(date, libelle, montant, categorie) : montant negatif = depense, positif = revenu.
- lire_releve(chemin) -> liste d'Operation, dans l'ordre du fichier
- fusionner(existantes, nouvelles) -> liste : existantes + les nouvelles qui n'y sont pas deja
- categoriser(ops, regles) : regles = liste de (motif, categorie) ; 1re regle dont le motif est dans le libelle
  (sans tenir compte de la casse) ; sinon "autre"
- rapport_mensuel(ops, regles) -> {"AAAA-MM": {"depenses": ..., "revenus": ..., "par_categorie": {cat: total}}}
  (depenses en positif ; par_categorie : somme des montants, signe garde)
"""
import csv
import datetime
from dataclasses import dataclass


@dataclass
class Operation:
    date: datetime.date
    libelle: str
    montant: float
    categorie: str = ""


def _montant(texte):
    return float(texte.replace(" ", "").replace(",", "."))


def lire_releve(chemin):
    """Format Banque A : Date;Libelle;Montant (UTF-8), ex. 12/03/2026;CB CARREFOUR;-45,30"""
    ops = []
    with open(chemin, encoding="utf-8") as f:
        lecteur = csv.reader(f, delimiter=";")
        next(lecteur)
        for ligne in lecteur:
            if not ligne:
                continue
            j, m, a = ligne[0].split("/")
            ops.append(Operation(datetime.date(int(a), int(m), int(j)), ligne[1].strip(), _montant(ligne[2])))
    return ops


def fusionner(existantes, nouvelles):
    deja = {(o.date, o.libelle, o.montant) for o in existantes}
    return list(existantes) + [o for o in nouvelles if (o.date, o.libelle, o.montant) not in deja]


def categoriser(ops, regles):
    for o in ops:
        o.categorie = "autre"
        for motif, cat in regles:
            if motif.lower() in o.libelle.lower():
                o.categorie = cat
                break
    return ops


def rapport_mensuel(ops, regles=()):
    categoriser(ops, regles)
    rapport = {}
    for o in ops:
        mois = rapport.setdefault(o.date.strftime("%Y-%m"), {"depenses": 0, "revenus": 0, "par_categorie": {}})
        if o.montant < 0:
            mois["depenses"] += -o.montant
        else:
            mois["revenus"] += o.montant
        mois["par_categorie"][o.categorie] = mois["par_categorie"].get(o.categorie, 0) + o.montant
    return rapport
