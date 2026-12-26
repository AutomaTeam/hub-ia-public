"""Suites de tests : integrees (dossier suites), personnelles (Donnees\\LaboLLM\\suites) et generees
(vitesse, contexte long)."""
import json
import random
import re

from . import config

GENERATED = {
    "vitesse": {"id": "vitesse", "name": "Vitesse", "icon": "⚡", "generated": True, "builtin": True,
                "description": "llama-bench (lecture pp / écriture tg) pour un modèle local, plus des mesures en "
                               "conditions réelles via l'API (premier jeton, écriture longue, lecture d'un long texte)."},
    "contexte_long": {"id": "contexte_long", "name": "Contexte long", "icon": "🧵", "generated": True, "builtin": True,
                      "description": "Aiguille dans une botte de foin : retrouver une information cachée à 10 %, 50 % "
                                     "ou 90 % d'un long texte, jusqu'à la taille de contexte choisie, plus un "
                                     "raisonnement sur deux faits éloignés."},
}

# Suites generees v2 (labo/generateurs.py) : questions tirees au hasard d'apres la graine, reponses calculees
_V2 = {
    "raisonnement_v2": ("Raisonnement (tirage)", "🧮", "44 problèmes à nombres tirés au hasard (durées, âges, pourcentages, débits, restes, combinatoire, monnaie...). Réponse exacte calculée par le Labo."),
    "logique_v2": ("Logique (tirage)", "🧩", "40 énigmes générées à solution unique vérifiée : files d'attente à indices, menteurs et sincères."),
    "consignes_v2": ("Consignes (tirage)", "📏", "40 consignes à contraintes vérifiables combinées (lignes, mots, mots interdits, majuscules, JSON, ordre). Tout ou rien par épreuve."),
    "code_v2": ("Code (tirage)", "🐍", "40 fonctions Python à paramètres tirés au hasard, vérifiées par des tests calculés (cas limites compris)."),
    "tableaux_v2": ("Longs tableaux (tirage)", "📋", "20 registres de 200 à 600 lignes à filtrer et additionner (règle de version et de statut)."),
    "outils_v2": ("Outils (tirage)", "🛠️", "40 demandes : bon outil avec les bons arguments (dates relatives, devises, heures), ou pas d'outil quand il n'en faut pas."),
}
for _sid, (_nom, _ico, _desc) in _V2.items():
    GENERATED[_sid] = {"id": _sid, "name": _nom, "icon": _ico, "generated": True, "builtin": True, "v2": True,
                       "description": _desc + " Même graine = mêmes questions ; changer la graine = nouveau tirage."}
from .generateurs import OUTILS_DEF as _OUTILS_DEF  # noqa: E402
GENERATED["outils_v2"]["tools"] = _OUTILS_DEF


def _load_dir(d, builtin):
    out = {}
    for f in sorted(d.glob("*.json")):
        try:
            s = json.loads(f.read_text(encoding="utf-8"))
            s["builtin"] = builtin
            s["file"] = str(f)
            out[s["id"]] = s
        except Exception as e:
            out[f.stem] = {"id": f.stem, "name": f.stem, "error": str(e), "tests": [], "builtin": builtin}
    return out


def all_suites():
    s = {}
    s.update(GENERATED)
    s.update(_load_dir(config.SUITES_DIR, True))
    s.update(_load_dir(config.USER_SUITES_DIR, False))
    order = ["vitesse", "raisonnement_v2", "logique_v2", "code_v2", "consignes_v2", "outils_v2", "tableaux_v2",
             "raisonnement", "code", "consignes", "francais", "connaissances", "outils", "contexte_long", "redaction"]
    return sorted(s.values(), key=lambda x: (order.index(x["id"]) if x["id"] in order else 99, x["name"]))


def get(sid):
    return next((s for s in all_suites() if s["id"] == sid), None)


def save_user(suite):
    sid = re.sub(r"[^a-z0-9_]+", "_", (suite.get("id") or suite.get("name") or "perso").lower()).strip("_") or "perso"
    if sid in GENERATED or (config.SUITES_DIR / f"{sid}.json").exists():
        sid = "perso_" + sid
    suite["id"] = sid
    for i, t in enumerate(suite.get("tests") or []):
        t.setdefault("id", f"p{i + 1:02d}")
        if not t.get("eval"):
            raise ValueError(f"test {t['id']} : correcteur manquant")
    clean = {k: v for k, v in suite.items() if k not in ("builtin", "file")}
    (config.USER_SUITES_DIR / f"{sid}.json").write_text(json.dumps(clean, ensure_ascii=False, indent=1), encoding="utf-8")
    return clean


def delete_user(sid):
    p = config.USER_SUITES_DIR / f"{sid}.json"
    if p.exists():
        p.unlink()


# -- Contexte long ------------------------------------------------------------------------------------------------
_SUJETS = ["Le vieux phare", "La rivière", "Le marché du samedi", "Le jardinier", "La bibliothèque municipale",
           "Le boulanger du quartier", "La forêt de chênes", "Le petit port", "La gare de campagne", "L'atelier du potier"]
_VERBES = ["accueillait", "observait", "longeait", "traversait", "abritait", "éclairait", "rassemblait", "protégeait"]
_COMPL = ["les promeneurs du dimanche", "une brume légère", "des collines couvertes de vignes", "les enfants du village",
          "un chemin de pierres anciennes", "des barques colorées", "les premiers rayons du matin",
          "une odeur de pain chaud", "le bruit régulier des vagues", "des étagères chargées de livres"]
_FINS = ["comme chaque année à la même saison.", "sans que personne ne s'en étonne.", "depuis plus d'un siècle.",
         "au grand plaisir des habitants.", "pendant que le vent soufflait doucement.", "jusqu'à la tombée de la nuit."]


def filler(n_chars, seed):
    rnd = random.Random(seed)
    parts, total = [], 0
    while total < n_chars:
        s = f"{rnd.choice(_SUJETS)} {rnd.choice(_VERBES)} {rnd.choice(_COMPL)} {rnd.choice(_FINS)}"
        parts.append(s)
        total += len(s) + 1
    return " ".join(parts)


def long_context_tests(max_ctx):
    """Tailles adaptees au contexte disponible (marge pour la consigne et la reponse)."""
    sizes = [s for s in (2000, 8000, 16000, 32000, 64000, 120000) if s <= int(max_ctx * 0.85) - 600]
    if not sizes:
        sizes = [max(500, int(max_ctx * 0.6))]
    tests = []
    for size in sizes:
        for depth in (0.1, 0.5, 0.9):
            rnd = random.Random(size * 7 + int(depth * 100))
            code = f"{rnd.randint(100, 999)}-{rnd.choice('ABCDEFGHJKLMNPQRSTUVWXYZ')}{rnd.randint(10, 99)}"
            hay = filler(int(size * CHARS_PER_TOKEN), seed=size + int(depth * 1000))
            cut = int(len(hay) * depth)
            cut = hay.find(". ", cut) + 2 if hay.find(". ", cut) != -1 else cut
            needle = f" Note importante : le code secret du coffre de la mairie est {code}. "
            text = hay[:cut] + needle + hay[cut:]
            tests.append({"id": f"lc{size // 1000}k_{int(depth * 100)}",
                          "title": f"{size // 1000}k jetons, aiguille à {int(depth * 100)} %",
                          "prompt": f"Voici un long document :\n\n{text}\n\nQuestion : quel est le code secret du coffre "
                                    f"de la mairie ? Réponds uniquement par le code.",
                          "eval": {"type": "contains", "value": code}, "max_tokens": 64, "size": size})
    size = sizes[-1]
    hay = filler(int(size * CHARS_PER_TOKEN), seed=4242)
    a, b = int(len(hay) * 0.2), int(len(hay) * 0.75)
    a = hay.find(". ", a) + 2
    b = hay.find(". ", b) + 2
    text = (hay[:a] + " Le gardien du phare s'appelle Octave. " + hay[a:b] +
            " Octave est né il y a exactement 47 ans. " + hay[b:])
    tests.append({"id": f"lc{size // 1000}k_raisonnement", "title": f"{size // 1000}k jetons, deux faits à relier",
                  "prompt": f"Voici un long document :\n\n{text}\n\nQuestion : quel âge a le gardien du phare ? "
                            f"Termine par « Réponse : <nombre> ».",
                  "eval": {"type": "number", "value": 47}, "max_tokens": 256, "size": size})
    return tests


CHARS_PER_TOKEN = 4.0     # texte de remplissage francais : ~4,2 caracteres par jeton (mesure Qwen) ; marge

SPEED_PROMPT_LONG = ("Écris une très longue histoire détaillée sur un voyage en montagne, avec de nombreux "
                     "personnages et des descriptions précises.")
