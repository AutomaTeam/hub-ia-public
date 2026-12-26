"""Outils du musée fictif pour les essais d'appels natifs, intégralement en mémoire."""
import json
import re
from copy import deepcopy


_EXPOS = {
    "EX-218": {"titre": "Verre et lumière", "salle": "B-12", "niveau": 2, "fermeture": "18:15", "tarif": 425},
    "EX-731": {"titre": "Les astres de papier", "salle": "D-04", "niveau": 0, "fermeture": "17:35", "tarif": 650},
    "EX-862": {"titre": "Bleus de la vallée", "salle": "R-09", "niveau": 1, "fermeture": "19:10", "tarif": 780},
}
_REMPLACEMENTS = {"EX-460": "EX-862"}
_FORFAIT_GUIDE = 1175


def _outil(nom, description, **champs):
    return {"type": "function", "function": {
        "name": nom, "description": description,
        "parameters": {"type": "object", "properties": champs, "required": list(champs),
                       "additionalProperties": False},
    }}


_CODE = {"type": "string", "pattern": "^EX-[0-9]{3}$", "description": "Code d’exposition au format EX-NNN."}
_OUTILS = [
    _outil("trouver_exposition", "Cherche le code d’une exposition à partir de son titre exact.",
           titre={"type": "string", "minLength": 1, "maxLength": 80}),
    _outil("lire_fiche", "Donne la salle, le niveau et l’heure de fermeture d’une exposition.",
           code=_CODE),
    _outil("estimer_visite", "Calcule le prix total en centimes pour un groupe, sans réservation.",
           code=_CODE,
           visiteurs={"type": "integer", "minimum": 1, "maximum": 30},
           guide={"type": "boolean", "description": "Vrai si le groupe souhaite un guide."}),
]
_SCHEMAS = {t["function"]["name"]: t["function"]["parameters"]["properties"] for t in _OUTILS}


def _retour(**donnees):
    texte = json.dumps(donnees, ensure_ascii=False, separators=(",", ":"))
    return {"isError": "erreur" in donnees, "content": [{"type": "text", "text": texte}]}


def _valider(nom, args):
    """Le schéma publié est aussi la source des contraintes appliquées avant l'appel."""
    if type(nom) is not str or nom not in _SCHEMAS:
        return "Outil inconnu. Outils disponibles : " + ", ".join(_SCHEMAS)
    champs = _SCHEMAS[nom]
    if type(args) is not dict or args.keys() != champs.keys():
        return "Fournissez un objet JSON avec exactement ces champs : " + ", ".join(champs)
    for cle, spec in champs.items():
        valeur = args[cle]
        if spec["type"] == "integer":
            if type(valeur) is not int or not spec["minimum"] <= valeur <= spec["maximum"]:
                return f"{cle} doit être un entier de {spec['minimum']} à {spec['maximum']}."
        elif spec["type"] == "boolean":
            if type(valeur) is not bool:
                return f"{cle} doit être un booléen JSON (true ou false)."
        elif spec["type"] == "string":
            if type(valeur) is not str:
                return f"{cle} doit être une chaîne de caractères."
            if "pattern" in spec and not re.fullmatch(spec["pattern"], valeur):
                return spec["description"]
            if "maxLength" in spec and (not valeur.strip() or not spec["minLength"] <= len(valeur) <= spec["maxLength"]):
                return f"{cle} doit contenir de 1 à {spec['maxLength']} caractères et ne pas être vide."
        else:
            return f"Type de champ non pris en charge pour {cle}."
    return None


def _executer(nom, args):
    if nom == "trouver_exposition":
        for code, expo in _EXPOS.items():
            if expo["titre"] == args["titre"]:
                return _retour(code=code)
        return _retour(erreur="Titre introuvable. Vérifiez la casse et les accents.")

    code = args["code"]
    if code in _REMPLACEMENTS:
        return _retour(erreur="Code obsolète. Réessayez avec le nouveau code.",
                       nouveau_code=_REMPLACEMENTS[code])
    if code not in _EXPOS:
        return _retour(erreur="Aucune exposition pour ce code.")
    expo = _EXPOS[code]
    if nom == "lire_fiche":
        return _retour(code=code, salle=expo["salle"], niveau=expo["niveau"], fermeture=expo["fermeture"])
    if nom == "estimer_visite":
        total = expo["tarif"] * args["visiteurs"] + (_FORFAIT_GUIDE if args["guide"] else 0)
        return _retour(code=code, total_centimes=total)
    return _retour(erreur="Outil non implémenté.")


class NativeBench:
    """Même contrat d'appel que les autres bancs d'outils. Aucune ressource externe."""

    def __init__(self):
        self.tools = deepcopy(_OUTILS)

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc_value, traceback):
        return False

    def call(self, name, args):
        erreur = _valider(name, args)
        if erreur:
            return _retour(erreur=erreur)
        return _executer(name, args)
