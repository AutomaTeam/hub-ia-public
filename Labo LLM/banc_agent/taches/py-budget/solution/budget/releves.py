"""Import des releves bancaires (CSV) et rapport mensuel.

Operation(date, libelle, montant, categorie) : montant negatif = depense, positif = revenu.
- lire_releve(chemin) -> liste d'Operation, dans l'ordre du fichier
- fusionner(existantes, nouvelles) -> liste : existantes + les nouvelles qui n'y sont pas deja
- categoriser(ops, regles) : regles = liste de (motif, categorie) ; 1re regle dont le motif est dans le libelle
  (sans tenir compte de la casse) ; sinon "autre"
- rapport_mensuel(ops, regles) -> {"AAAA-MM": {"depenses": ..., "revenus": ..., "par_categorie": {cat: total}}}
  (depenses en positif ; par_categorie : somme des montants, signe garde)
"""
import collections
import csv
import datetime
import io
import re
from dataclasses import dataclass
from decimal import Decimal, InvalidOperation


@dataclass
class Operation:
    date: datetime.date
    libelle: str
    montant: Decimal
    categorie: str = ""


def _montant(texte):
    t = re.sub(r"[\s  €]", "", texte or "")
    if not t:
        return None
    if "," in t:
        t = t.replace(".", "").replace(",", ".")
    try:
        return Decimal(t)
    except InvalidOperation:
        raise ValueError("montant illisible : %r" % texte)


def _date(texte):
    j, m, a = texte.strip().split("/")
    return datetime.date(int(a), int(m), int(j))


def _texte(chemin):
    octets = open(chemin, "rb").read()
    if octets.startswith(b"\xef\xbb\xbf"):
        return octets[3:].decode("utf-8")
    try:
        return octets.decode("utf-8")
    except UnicodeDecodeError:
        return octets.decode("cp1252")


def _norm(cellule):
    return cellule.strip().lower().replace("é", "e").replace("è", "e")


def lire_releve(chemin):
    """Banque A : Date;Libelle;Montant. Banque B : lignes d'en-tete libres, puis Date;Date de valeur;Debit;Credit;Libelle;Solde."""
    lignes = list(csv.reader(io.StringIO(_texte(chemin)), delimiter=";"))
    for i, ligne in enumerate(lignes):
        entete = [_norm(c) for c in ligne]
        if entete[:3] == ["date", "libelle", "montant"]:
            return _lire(lignes[i + 1:], lambda l: (l[0], l[1], _montant(l[2])))
        if entete[:5] == ["date", "date de valeur", "debit", "credit", "libelle"]:
            def b(l):
                debit, credit = _montant(l[2]), _montant(l[3])
                if debit is None and credit is None:
                    raise ValueError("ni debit ni credit")
                return l[0], l[4], (credit or 0) - (debit or 0)
            return _lire(lignes[i + 1:], b)
    raise ValueError("format de releve inconnu : %s" % chemin)


def _lire(lignes, champs):
    ops = []
    for ligne in lignes:
        if not any(c.strip() for c in ligne):
            if ops:
                break           # fin du tableau (pied de page eventuel apres une ligne vide)
            continue
        date, libelle, montant = champs(ligne)
        ops.append(Operation(_date(date), libelle.strip(), montant))
    return ops


def _cle(o):
    return (o.date, o.libelle, o.montant)


def fusionner(existantes, nouvelles):
    deja = collections.Counter(_cle(o) for o in existantes)
    vus = collections.Counter()
    ajout = []
    for o in nouvelles:
        vus[_cle(o)] += 1
        if vus[_cle(o)] > deja[_cle(o)]:
            ajout.append(o)
    return list(existantes) + ajout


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
        mois = rapport.setdefault(o.date.strftime("%Y-%m"), {"depenses": Decimal("0"), "revenus": Decimal("0"), "par_categorie": {}})
        montant = Decimal(o.montant)
        if montant < 0:
            mois["depenses"] += -montant
        else:
            mois["revenus"] += montant
        mois["par_categorie"][o.categorie] = mois["par_categorie"].get(o.categorie, Decimal("0")) + montant
    return rapport
