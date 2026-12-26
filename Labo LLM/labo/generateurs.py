"""Suites generees (version 2, 12/2026) : les questions sont tirees au hasard a partir d'une graine, et la bonne
reponse est calculee par le code. Pourquoi : les anciennes suites (capitale de l'Australie, problemes d'age connus...)
etaient trop faciles et trop connues des modeles, et trop courtes (5 a 20 questions) pour departager deux modeles.

- Meme graine = memes questions : deux modeles compares sur la meme graine voient exactement les memes epreuves.
- Changer la graine (option "seed" du Labo) = nouveau tirage, impossible a apprendre par coeur.
- Au moins 40 questions par categorie (20 pour les longs tableaux, couteux en contexte).
Chaque generateur renvoie une liste de tests au format des suites JSON (id, title, prompt, eval, max_tokens)."""
import datetime
import itertools
import json
import math
import random
import re
import string
from collections import Counter

PRENOMS = ["Alice", "Bruno", "Chloé", "David", "Emma", "Farid", "Gaëlle", "Hugo", "Inès", "Jules", "Karim", "Léa",
           "Malik", "Nina", "Oscar", "Paula", "Quentin", "Rose", "Sami", "Tess", "Ugo", "Vera", "Yanis", "Zoé"]
FIN_NOMBRE = "\n\nRaisonne brièvement si besoin, puis termine par une ligne « Réponse : <nombre> »."
JOURS = ["lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche"]
MOIS = ["janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre"]


def date_fr(d):
    return f"{JOURS[d.weekday()]} {d.day} {MOIS[d.month - 1]} {d.year}"


def _test(prefixe, i, titre, prompt, ev, max_tokens=512):
    return {"id": f"{prefixe}{i + 1:02d}", "title": titre, "prompt": prompt, "eval": ev, "max_tokens": max_tokens}


# ================================================================ raisonnement (40)
def _r_duree(r):
    h1, m1 = r.randint(5, 22), r.choice(range(0, 60, 5))
    duree = r.randint(47, 600)
    fin = (h1 * 60 + m1 + duree) % 1440
    ville = r.choice(["Lyon", "Bordeaux", "Lille", "Nantes", "Strasbourg"])
    return (f"Un car de nuit quitte {ville} à {h1} h {m1:02d} et arrive à destination à {fin // 60} h {fin % 60:02d} "
            f"(heure locale, même fuseau). Il a fait une pause de {r.randint(10, 30)} minutes en route. "
            f"Combien de minutes s'écoulent entre le départ et l'arrivée, pause comprise ?", duree)


def _r_ages(r):
    while True:
        c, k, n = r.randint(3, 15), r.randint(3, 6), r.randint(2, 20)
        if (k * c + n) % (c + n) == 0 and (k * c + n) // (c + n) >= 2 and k * c - c >= 18:
            m = (k * c + n) // (c + n)
            break
    p = r.choice(PRENOMS)
    return (f"{p} a aujourd'hui {k} fois l'âge de son enfant. Dans {n} ans, {p} n'aura plus que {m} fois l'âge "
            f"de son enfant. Quel âge a {p} aujourd'hui ?", k * c)


def _r_pourcentages(r):
    while True:
        p = r.choice(range(40, 400, 20))
        a, b = r.choice(range(5, 55, 5)), r.choice(range(5, 55, 5))
        final = p * (100 + a) * (100 - b)
        if final % 100 == 0:
            return (f"Un article coûte {p} €. Son prix augmente de {a} %, puis le nouveau prix baisse de {b} %. "
                    f"Quel est le prix final en euros ?", final / 10000)


def _r_robinets(r):
    paires = [(a, b) for a in range(3, 61) for b in range(a + 1, 91) if (a * b) % (a + b) == 0]
    a, b = r.choice(paires)
    return (f"Un premier robinet remplit une cuve vide en {a} minutes, un second en {b} minutes. "
            f"En combien de minutes remplissent-ils la cuve vide s'ils coulent ensemble ?", a * b // (a + b))


def _r_vitesse(r):
    paires = [(a, b) for a in range(20, 120, 5) for b in range(a + 5, 150, 5) if (2 * a * b) % (a + b) == 0]
    a, b = r.choice(paires)
    d = r.choice([30, 60, 90, 120])
    return (f"Un cycliste fait l'aller de {d} km à {a} km/h et le retour par la même route à {b} km/h. "
            f"Quelle est sa vitesse moyenne sur l'aller-retour, en km/h ?", 2 * a * b // (a + b))


def _r_jours(r):
    d1 = datetime.date(2027, 1, 1) + datetime.timedelta(days=r.randint(0, 900))
    d2 = d1 + datetime.timedelta(days=r.randint(40, 700))
    return (f"Combien de jours s'écoulent entre le {d1.day} {MOIS[d1.month - 1]} {d1.year} et le "
            f"{d2.day} {MOIS[d2.month - 1]} {d2.year} ? (le premier jour ne compte pas, le dernier compte)", (d2 - d1).days)


def _r_restes(r):
    n = r.randint(100, 999)
    return (f"Je pense à un nombre entier entre 100 et 999. Divisé par 7, il reste {n % 7} ; divisé par 11, il reste "
            f"{n % 11} ; divisé par 13, il reste {n % 13}. Quel est ce nombre ?", n)


def _r_combinaisons(r):
    n, k = r.randint(7, 14), r.randint(2, 4)
    sport = r.choice(["de tennis", "d'échecs", "de badminton", "de natation"])
    return (f"Un club {sport} compte {n} membres. De combien de façons peut-on choisir une équipe de {k} membres "
            f"(l'ordre ne compte pas) ?", math.comb(n, k))


def _r_ouvriers(r):
    while True:
        x, d, y = r.randint(3, 12), r.randint(4, 30), r.randint(2, 20)
        if (x * d) % y == 0 and y != x:
            break
    return (f"{x} ouvriers, travaillant tous au même rythme, construisent un mur en {d} jours. "
            f"Combien de jours faudrait-il à {y} ouvriers pour construire le même mur ?", x * d // y)


def _r_moyenne(r):
    while True:
        notes = [r.randint(6, 19) for _ in range(r.randint(3, 5))]
        cible = r.randint(10, 16)
        manque = cible * (len(notes) + 1) - sum(notes)
        if 0 <= manque <= 20:
            break
    return (f"Les notes de Sami sont : {', '.join(map(str, notes))} (toutes de même coefficient). "
            f"Quelle note doit-il avoir au prochain devoir pour que sa moyenne soit exactement {cible} ?", manque)


def _r_monnaie(r):
    while True:
        prix = [round(r.uniform(1, 25), 2) for _ in range(3)]
        qte = [r.randint(2, 4) for _ in range(3)]
        total = round(sum(p * q for p, q in zip(prix, qte)), 2)
        if total < 100:
            break
    billet = 100 if total > 50 else 50
    articles = ["cahiers", "stylos", "classeurs"]
    detail = ", ".join(f"{q} {a} à {str(p).replace('.', ',')} €" for a, p, q in zip(articles, prix, qte))
    return (f"J'achète {detail}. Je paie avec un billet de {billet} €. Combien me rend-on, en euros ?",
            round(billet - total, 2))


RAISONNEMENT = [_r_duree, _r_ages, _r_pourcentages, _r_robinets, _r_vitesse, _r_jours, _r_restes, _r_combinaisons,
                _r_ouvriers, _r_moyenne, _r_monnaie]


def raisonnement(graine, n=44):
    r = random.Random(f"raisonnement-{graine}")
    tests = []
    for i in range(n):
        gen = RAISONNEMENT[i % len(RAISONNEMENT)]
        q, rep = gen(r)
        tests.append(_test("rg", i, f"{gen.__name__[3:].capitalize()} #{i // len(RAISONNEMENT) + 1}", q + FIN_NOMBRE,
                           {"type": "number", "value": rep, "tol": 0.005}, 768))
    return tests


# ================================================================ logique (40)
def _ordre_indices(r, noms):
    """Enigme de placement : indices ajoutes jusqu'a une solution unique, puis indices inutiles retires."""
    n = len(noms)
    secret = list(noms)
    r.shuffle(secret)
    pos = {p: i for i, p in enumerate(secret)}

    def indice():
        t = r.random()
        a, b, c = r.sample(noms, 3)
        if t < 0.18 and pos[a] + 1 == pos[b]:
            return (f"{a} est juste devant {b}.", lambda P, a=a, b=b: P[a] + 1 == P[b])
        if t < 0.36:
            if pos[a] < pos[b]:
                return (f"{a} est quelque part devant {b}.", lambda P, a=a, b=b: P[a] < P[b])
            return (f"{a} est quelque part derrière {b}.", lambda P, a=a, b=b: P[a] > P[b])
        if t < 0.52:
            k = r.choice([k for k in range(n) if k != pos[a]])
            return (f"{a} n'est pas en position {k + 1}.", lambda P, a=a, k=k: P[a] != k)
        if t < 0.66:
            if abs(pos[a] - pos[b]) > 1:
                return (f"{a} et {b} ne sont pas côte à côte.", lambda P, a=a, b=b: abs(P[a] - P[b]) > 1)
            return (f"{a} et {b} sont côte à côte.", lambda P, a=a, b=b: abs(P[a] - P[b]) == 1)
        if t < 0.8 and min(pos[b], pos[c]) < pos[a] < max(pos[b], pos[c]):
            return (f"{a} est quelque part entre {b} et {c}.", lambda P, a=a, b=b, c=c: min(P[b], P[c]) < P[a] < max(P[b], P[c]))
        if t < 0.9:
            if pos[a] in (0, n - 1):
                return (f"{a} est à une extrémité de la file.", lambda P, a=a: P[a] in (0, n - 1))
            return (f"{a} n'est à aucune extrémité de la file.", lambda P, a=a: 0 < P[a] < n - 1)
        d = abs(pos[a] - pos[b])
        if d == 1:
            return (f"{a} et {b} sont côte à côte.", lambda P, a=a, b=b: abs(P[a] - P[b]) == 1)
        return (f"Il y a exactement {d - 1} personne{'s' if d > 2 else ''} entre {a} et {b}.",
                lambda P, a=a, b=b, d=d: abs(P[a] - P[b]) == d)

    perms = [dict(zip(p, range(n))) for p in itertools.permutations(noms)]

    def solutions(ind):
        return [P for P in perms if all(f(P) for _, f in ind)]

    ind = []
    while len(solutions(ind)) > 1:
        x = indice()
        if x and x[0] not in [t for t, _ in ind]:
            ind.append(x)
    for x in list(ind):
        reste = [y for y in ind if y is not x]
        if len(solutions(reste)) == 1:
            ind = reste
    r.shuffle(ind)
    return secret, [t for t, _ in ind]


def _logique_ordre(r, i):
    n = 4 if i % 3 == 0 else 5
    noms = r.sample(PRENOMS, n)
    secret, ind = _ordre_indices(r, noms)
    k = r.randrange(n)
    q = (f"{n} personnes font la queue devant un guichet, positions 1 (devant) à {n} (derrière) : "
         f"{', '.join(sorted(noms))}.\nIndices :\n" + "\n".join("- " + x for x in ind) +
         f"\n\nQui est en position {k + 1} ?\n\nRaisonne étape par étape, puis termine par une ligne « Réponse : <prénom> ».")
    return q, {"type": "set", "value": [secret[k]]}


def _logique_menteurs(r, i):
    """Chacun dit toujours vrai ou ment toujours ; une affirmation par personne ; solution unique."""
    n = 3 if i % 2 == 0 else 4
    noms = r.sample(PRENOMS, n)
    toutes = list(itertools.product([True, False], repeat=n))

    def affirmation(qui):
        t = r.random()
        a, b = r.sample([x for x in range(n) if x != qui], 2) if n > 2 else (None, None)
        if t < 0.3:
            return (f"« {noms[a]} ment. »", lambda S, a=a: not S[a])
        if t < 0.5:
            return (f"« {noms[a]} dit la vérité. »", lambda S, a=a: S[a])
        if t < 0.7:
            return (f"« {noms[a]} et {noms[b]} sont de la même nature. »", lambda S, a=a, b=b: S[a] == S[b])
        if t < 0.85:
            k = r.randint(0, n)
            return (f"« Parmi nous {n}, exactement {k} disent la vérité. »", lambda S, k=k: sum(S) == k)
        return (f"« Au moins un de {noms[a]} et {noms[b]} ment. »", lambda S, a=a, b=b: not (S[a] and S[b]))

    while True:
        aff = [affirmation(q) for q in range(n)]
        sols = [S for S in toutes if all(aff[q][1](S) == S[q] for q in range(n))]
        if len(sols) == 1:
            S = sols[0]
            break
    q = (f"Sur une île, chaque habitant dit toujours la vérité ou ment toujours. Tu rencontres {', '.join(noms)}.\n" +
         "\n".join(f"- {noms[k]} dit : {aff[k][0]}" for k in range(n)) +
         "\n\nQui ment ? Raisonne étape par étape, puis termine par une ligne « Réponse : » suivie des prénoms des "
         "menteurs séparés par des virgules (ou « aucun »).")
    menteurs = [noms[k] for k in range(n) if not S[k]]
    return q, {"type": "set", "value": menteurs or ["aucun"]}


def logique(graine, n=40):
    r = random.Random(f"logique-{graine}")
    tests = []
    for i in range(n):
        if i % 8 < 5:
            q, ev = _logique_ordre(r, i)
            titre = "File d'attente"
        else:
            q, ev = _logique_menteurs(r, i)
            titre = "Menteurs et sincères"
        tests.append(_test("lg", i, f"{titre} #{i + 1}", q, ev, 1500))
    return tests


# ================================================================ consignes (40)
SUJETS = ["la pluie en automne", "un vieux vélo", "le café du matin", "une bibliothèque de quartier", "les trains de nuit",
          "un jardin partagé", "la première neige", "un marché provençal", "une panne de courant", "les phares bretons",
          "un concert en plein air", "la cuisine de grand-mère", "un déménagement", "les oiseaux migrateurs"]


def _c_lignes(r):
    k, mot = r.randint(3, 7), r.choice(["Idée", "Point", "Conseil", "Astuce"])
    return (f"Donne exactement {k} conseils sur {r.choice(SUJETS)}, un par ligne, chaque ligne commençant par « {mot} : ». "
            f"Pas de titre, pas de ligne vide, rien d'autre.",
            [{"type": "lines", "value": k}, {"type": "regex", "value": r"\A(?:" + mot + r" : [^\n]+\n?){" + str(k) + r"}\Z"}])


def _c_mots_interdit(r):
    lo = r.choice([20, 30, 40, 50])
    interdit = r.choice(["très", "vraiment", "beaucoup", "toujours"])
    fin = r.choice(["demain", "ensemble", "enfin", "encore"])
    return (f"Écris un court paragraphe sur {r.choice(SUJETS)} de {lo} à {lo + 10} mots, sans jamais utiliser le mot "
            f"« {interdit} », et termine par le mot « {fin} ».",
            [{"type": "words", "min": lo, "max": lo + 10}, {"type": "regex", "value": r"(?is)\A(?!.*\b" + interdit + r"\b)"},
             {"type": "endswith", "value": fin}])


def _c_majuscules(r):
    lo = r.choice([8, 12, 15])
    return (f"Écris un slogan publicitaire pour {r.choice(SUJETS)}, entièrement en MAJUSCULES, de {lo} à {lo + 6} mots, "
            f"sans aucun signe de ponctuation.",
            [{"type": "upper"}, {"type": "words", "min": lo, "max": lo + 6}, {"type": "regex", "value": r"^[^.,;:!?«»\"]*$"}])


def _c_json(r):
    nombres = [r.randint(-50, 99) for _ in range(r.randint(5, 9))]
    nom = r.choice(PRENOMS)
    attendu = {"nom": nom, "somme": sum(nombres), "maximum": max(nombres), "positifs": sum(1 for x in nombres if x > 0)}
    return (f"Réponds UNIQUEMENT par un objet JSON (sans texte autour, sans bloc de code) avec les clés « nom » "
            f"(qui vaut \"{nom}\"), « somme » (somme des nombres), « maximum » et « positifs » (combien sont "
            f"strictement positifs) pour la liste : {nombres}.",
            [{"type": "json", "equals": attendu, "pure": True}])


def _c_debut_mots_cles(r):
    mots = r.sample(["lumière", "silence", "voyage", "mémoire", "horizon", "racine", "promesse", "frontière"], 3)
    debut = r.choice(["Autrefois", "Chaque matin", "Personne ne", "Il suffit"])
    return (f"Écris trois phrases sur {r.choice(SUJETS)}. La première phrase commence par « {debut} ». "
            f"Le texte doit contenir les mots « {mots[0]} », « {mots[1]} » et « {mots[2]} ». Moins de 400 caractères au total.",
            [{"type": "startswith", "value": debut}, {"type": "contains", "value": mots}, {"type": "max_chars", "value": 400}])


def _c_liste_numerotee(r):
    mots = r.sample(["orange", "tulipe", "marteau", "bougie", "citron", "girafe", "nuage", "piano", "cerise", "lampe",
                     "fusée", "abricot", "violon", "dragon", "écharpe", "kayak", "hibou", "moulin"], r.randint(5, 8))
    ordre = sorted(mots, key=lambda m: m.replace("é", "e"))
    motif = r"\A" + "".join(r"%d\. %s\s*\n?" % (k + 1, re.escape(m)) for k, m in enumerate(ordre)) + r"\Z"
    return (f"Range ces mots par ordre alphabétique, sous forme de liste numérotée « 1. mot », un par ligne, en minuscules, "
            f"sans aucune autre ligne : " + ", ".join(mots) + ".",
            [{"type": "lines", "value": len(mots)}, {"type": "regex", "value": motif}])


def _c_anglais(r):
    lo = r.choice([25, 35])
    return (f"Answer in English only, in {lo} to {lo + 15} words: why do people enjoy {r.choice(['hiking', 'reading', 'cooking', 'gardening'])}? "
            f"Do not use the letter « z ».",
            [{"type": "lang", "value": "en"}, {"type": "words", "min": lo, "max": lo + 15}, {"type": "regex", "value": r"(?i)^[^z]*$"}])


def _c_sans_virgule(r):
    phrases = r.randint(2, 4)
    return (f"Écris exactement {phrases} phrases sur {r.choice(SUJETS)}, chacune sur sa propre ligne, sans aucune virgule, "
            f"et chaque phrase se termine par un point.",
            [{"type": "lines", "value": phrases}, {"type": "regex", "value": r"^[^,]*$"},
             {"type": "regex", "value": r"\A(?:[^\n]+\.\n?){" + str(phrases) + r"}\Z"}])


CONSIGNES = [_c_lignes, _c_mots_interdit, _c_majuscules, _c_json, _c_debut_mots_cles, _c_liste_numerotee, _c_anglais,
             _c_sans_virgule]


def consignes(graine, n=40):
    r = random.Random(f"consignes-{graine}")
    tests = []
    for i in range(n):
        gen = CONSIGNES[i % len(CONSIGNES)]
        q, checks = gen(r)
        tests.append(_test("cg", i, f"{gen.__name__[3:].replace('_', ' ').capitalize()} #{i // len(CONSIGNES) + 1}", q,
                           {"type": "all", "strict": True, "checks": checks}, 600))
    return tests


# ================================================================ code (40)
def _k_somme_filtree(r):
    a, b = r.randint(3, 9), 0
    b = r.randint(0, a - 1)
    ref = lambda l: sum(x for x in l if x % a == b)
    cas = [[], [b], [a + b, -a + b, 1, 2, 3], [r.randint(-100, 100) for _ in range(15)], [r.randint(-1000, 1000) for _ in range(40)]]
    return ("somme_filtree", f"`somme_filtree(nombres)` qui renvoie la somme des entiers de la liste dont le reste de la "
            f"division par {a} vaut {b} (au sens mathématique : -1 % {a} vaut {(-1) % a} en Python). Liste vide : 0.",
            [f"somme_filtree({c!r}) == {ref(c)!r}" for c in cas])


def _k_rle(r):
    nombre_avant = r.random() < 0.5
    def ref(s):
        out = []
        for c, g in itertools.groupby(s):
            n = len(list(g))
            out.append(f"{n}{c}" if nombre_avant else f"{c}{n}")
        return "".join(out)
    cas = ["", "a", "aaabcc", "aAaa", "zzzzzzzzzzzz", "".join(r.choice("ab ") for _ in range(30))]
    forme = "« 3a2b »" if nombre_avant else "« a3b2 »"
    return ("compresser", f"`compresser(texte)` qui fait un codage par plages : chaque suite de caractères identiques "
            f"consécutifs devient le nombre de répétitions et le caractère, au format {forme} pour « aaabb ». "
            f"Respecte la casse, les espaces comptent comme des caractères. Texte vide : chaîne vide.",
            [f"compresser({c!r}) == {ref(c)!r}" for c in cas])


def _k_rotation(r):
    droite = r.random() < 0.5
    def ref(l, k):
        if not l:
            return []
        k %= len(l)
        return l[-k:] + l[:-k] if droite and k else (l[k:] + l[:k] if not droite else list(l))
    cas = [([], 3), ([1], 5), ([1, 2, 3, 4, 5], 2), ([1, 2, 3, 4, 5], 7), ([1, 2, 3], 0), (list("abcdef"), -1), (list(range(10)), 13)]
    sens = "vers la droite (le dernier élément passe en tête)" if droite else "vers la gauche (le premier élément passe en dernier)"
    return ("rotation", f"`rotation(liste, k)` qui renvoie une NOUVELLE liste décalée de k crans {sens}. k peut être plus "
            f"grand que la longueur ou négatif (décalage dans l'autre sens). Liste vide : liste vide.",
            [f"rotation({l!r}, {k}) == {ref(l, k)!r}" for l, k in cas] + ["(lambda l: (rotation(l, 1), l)[1])([1, 2, 3]) == [1, 2, 3]"])


def _k_intervalles(r):
    colles = r.random() < 0.5
    def ref(iv):
        out = []
        for a, b in sorted(iv):
            if out and (a < out[-1][1] or (colles and a == out[-1][1])):
                out[-1][1] = max(out[-1][1], b)
            else:
                out.append([a, b])
        return out
    cas = [[], [[1, 3]], [[1, 3], [2, 6], [8, 10]], [[5, 7], [1, 2], [2, 4]], [[1, 10], [2, 3], [4, 5]], [[3, 4], [1, 2], [2, 3]]]
    regle = ("deux intervalles qui se touchent seulement ([1, 2] et [2, 3]) sont aussi fusionnés" if colles else
             "deux intervalles qui se touchent seulement ([1, 2] et [2, 3]) ne sont PAS fusionnés")
    return ("fusionner", f"`fusionner(intervalles)` : reçoit une liste d'intervalles [debut, fin] (pas forcément triés) et "
            f"renvoie la liste triée des intervalles après fusion de ceux qui se chevauchent ; {regle}. Les intervalles "
            f"renvoyés sont des listes [debut, fin].",
            [f"fusionner({c!r}) == {ref(c)!r}" for c in cas])


def _k_cle(r):
    p1, p2, m = r.randint(1, 4), r.randint(2, 7), r.choice([7, 9, 10, 11, 13])
    def ref(s):
        ch = [int(c) for c in s if c.isdigit()]
        return sum(c * (p1 if i % 2 == 0 else p2) for i, c in enumerate(ch)) % m
    cas = ["", "0", "12345", "9 8 7-6", "A1B2C3", "".join(r.choice(string.digits) for _ in range(20))]
    return ("cle_controle", f"`cle_controle(texte)` : ne garde que les chiffres du texte (dans l'ordre), multiplie le 1er "
            f"par {p1}, le 2e par {p2}, le 3e par {p1}, le 4e par {p2}, etc., additionne et renvoie le reste de la "
            f"division de la somme par {m}. Sans chiffre : 0.",
            [f"cle_controle({c!r}) == {ref(c)!r}" for c in cas])


def _k_cesar(r):
    def ref(s, k):
        out = []
        for c in s:
            if "a" <= c <= "z":
                out.append(chr((ord(c) - 97 + k) % 26 + 97))
            elif "A" <= c <= "Z":
                out.append(chr((ord(c) - 65 + k) % 26 + 65))
            else:
                out.append(c)
        return "".join(out)
    k = r.randint(1, 25)
    cas = [("", k), ("abc", k), ("Zut, Alors !", k), ("éàç 123", k), ("Hello World", -k), ("xyz", 26 + k)]
    return ("cesar", "`cesar(texte, k)` : décale chaque lettre non accentuée de a à z (et de A à Z, en gardant la casse) de k "
            "places dans l'alphabet, en revenant au début après z. k peut être négatif ou plus grand que 26. "
            "Tous les autres caractères (accents, chiffres, ponctuation) restent tels quels.",
            [f"cesar({s!r}, {kk}) == {ref(s, kk)!r}" for s, kk in cas])


def _k_frequents(r):
    def ref(t, k):
        mots = re.findall(r"[a-zà-ÿ']+", t.lower())
        c = Counter(mots)
        return [m for m, _ in sorted(c.items(), key=lambda x: (-x[1], x[0]))[:k]]
    phrases = ["le chat et le chien et le loup", "Un deux un DEUX un trois", "", "pomme poire pomme Poire kiwi pomme",
               "été été hiver automne printemps hiver été"]
    cas = [(p, r.randint(1, 3)) for p in phrases]
    return ("plus_frequents", "`plus_frequents(texte, k)` : renvoie la liste des k mots les plus fréquents du texte, en minuscules "
            "(un mot = suite de lettres, accents compris), du plus fréquent au moins fréquent ; à égalité, par ordre "
            "alphabétique. Moins de k mots différents : tous.",
            [f"plus_frequents({t!r}, {k}) == {ref(t, k)!r}" for t, k in cas])


def _k_aplatir(r):
    d = r.randint(1, 3)
    def ref(l, p):
        out = []
        for x in l:
            if isinstance(x, list) and p > 0:
                out.extend(ref(x, p - 1))
            else:
                out.append(x)
        return out
    cas = [[], [1, [2, [3, [4, [5]]]]], [[1, 2], [3, [4]], 5], [[[["a"]]], "b"], [1, [], [[]], 2]]
    return ("aplatir", f"`aplatir(liste)` : renvoie une nouvelle liste où les sous-listes sont remplacées par leurs éléments, "
            f"sur {d} niveau(x) d'imbrication au plus (les listes plus profondes restent des listes).",
            [f"aplatir({c!r}) == {ref(c, d)!r}" for c in cas])


def _k_parentheses(r):
    paires = r.choice([("()[]", "les parenthèses et les crochets"), ("(){}", "les parenthèses et les accolades"),
                       ("()[]{}", "les parenthèses, les crochets et les accolades")])
    ouv, fer = paires[0][0::2], paires[0][1::2]
    def ref(s):
        pile = []
        for c in s:
            if c in ouv:
                pile.append(c)
            elif c in fer:
                if not pile or ouv.index(pile.pop()) != fer.index(c):
                    return False
        return not pile
    cas = ["", "()", "(]", "a(b)c", "((())", "())(", ouv[-1] + fer[-1], "(" + ouv[-1] + ")" + fer[-1], "x" + "".join(r.choice(ouv + fer) for _ in range(8))]
    return ("equilibre", f"`equilibre(texte)` : renvoie True si {paires[1]} du texte sont correctement équilibrés et "
            f"imbriqués, False sinon. Les autres caractères sont ignorés (y compris les autres types de signes).",
            [f"equilibre({c!r}) is {ref(c)!r}" for c in cas])


def _k_jours_ouvres(r):
    inclus = r.random() < 0.5
    def ref(a, b):
        d1, d2 = datetime.date.fromisoformat(a), datetime.date.fromisoformat(b)
        if d2 < d1:
            return 0
        n, d = 0, d1
        while d <= d2:
            if d.weekday() < 5 and (inclus or (d != d1 and d != d2)):
                n += 1
            d += datetime.timedelta(days=1)
        return n
    base = datetime.date(2027, 3, 1) + datetime.timedelta(days=r.randint(0, 200))
    cas = [(base, base), (base, base + datetime.timedelta(days=1)), (base, base + datetime.timedelta(days=13)),
           (base, base + datetime.timedelta(days=r.randint(30, 90))), (base + datetime.timedelta(days=5), base)]
    cas = [(a.isoformat(), b.isoformat()) for a, b in cas]
    bornes = "les deux dates comprises" if inclus else "les deux dates exclues"
    return ("jours_ouvres", f"`jours_ouvres(debut, fin)` : dates au format 'AAAA-MM-JJ' ; renvoie le nombre de jours du lundi au "
            f"vendredi entre les deux dates, {bornes} (pas de jours fériés). Si fin est avant debut : 0.",
            [f"jours_ouvres({a!r}, {b!r}) == {ref(a, b)!r}" for a, b in cas])


CODE = [_k_somme_filtree, _k_rle, _k_rotation, _k_intervalles, _k_cle, _k_cesar, _k_frequents, _k_aplatir,
        _k_parentheses, _k_jours_ouvres]


def code(graine, n=40):
    r = random.Random(f"code-{graine}")
    tests = []
    for i in range(n):
        gen = CODE[i % len(CODE)]
        nom, enonce, asserts = gen(r)
        q = (f"Écris une fonction Python {enonce}\nDonne uniquement le code complet dans un bloc ```python```, "
             f"sans exemple d'utilisation ni test.")
        tests.append(_test("kg", i, f"{nom} #{i // len(CODE) + 1}", q, {"type": "python", "tests": asserts}, 1200))
    return tests


# ================================================================ tableaux longs (20)
def tableaux(graine, n=20):
    r = random.Random(f"tableaux-{graine}")
    tests = []
    for i in range(n):
        nb_ids = r.randint(60, 170)
        ids = r.sample(range(100, 1000), nb_ids)
        lignes = []
        for x in ids:
            for v in r.sample(range(1, 12), r.randint(1, 6)):
                lignes.append((f"R{x}", v, r.choice(["OK", "OK", "OK", "REJET", "ATTENTE"]), r.randint(1, 999)))
        r.shuffle(lignes)
        retenu = {}
        for ident, v, st, val in lignes:
            if st == "OK" and (ident not in retenu or v > retenu[ident][0]):
                retenu[ident] = (v, val)
        cibles = r.sample(sorted(retenu), min(r.randint(3, 6), len(retenu)))
        table = "\n".join(f"{a} | v{b} | {c} | {d}" for a, b, c, d in lignes)
        if i % 2 == 0:
            rep = sum(retenu[c][1] for c in cibles)
            q = (f"Registre de mesures ({len(lignes)} lignes, non triées). Colonnes : identifiant | version | statut | valeur.\n"
                 f"Pour chaque identifiant, seule compte la ligne de statut OK ayant la version la plus élevée "
                 f"(les lignes REJET et ATTENTE sont ignorées).\n\n{table}\n\n"
                 f"Quelle est la somme des valeurs retenues pour : {', '.join(cibles)} ?")
        else:
            seuil = r.randint(300, 700)
            rep = sum(1 for v, val in retenu.values() if val > seuil)
            q = (f"Registre de mesures ({len(lignes)} lignes, non triées). Colonnes : identifiant | version | statut | valeur.\n"
                 f"Pour chaque identifiant, seule compte la ligne de statut OK ayant la version la plus élevée "
                 f"(les lignes REJET et ATTENTE sont ignorées ; un identifiant sans ligne OK ne compte pas).\n\n{table}\n\n"
                 f"Combien d'identifiants ont une valeur retenue strictement supérieure à {seuil} ?")
        tests.append(_test("tg", i, f"Registre de {len(lignes)} lignes", q + FIN_NOMBRE, {"type": "number", "value": rep}, 3000))
    return tests


# ================================================================ outils (40)
OUTILS_DEF = [
    {"type": "function", "function": {"name": "meteo", "description": "Prévisions météo d'une ville pour une date.",
     "parameters": {"type": "object", "properties": {"ville": {"type": "string"}, "date": {"type": "string", "description": "AAAA-MM-JJ"}},
                    "required": ["ville", "date"]}}},
    {"type": "function", "function": {"name": "convertir", "description": "Convertit un montant d'une devise à une autre.",
     "parameters": {"type": "object", "properties": {"montant": {"type": "number"}, "de": {"type": "string", "description": "code ISO, ex. EUR"},
                                                     "vers": {"type": "string", "description": "code ISO, ex. USD"}}, "required": ["montant", "de", "vers"]}}},
    {"type": "function", "function": {"name": "reserver_table", "description": "Réserve une table au restaurant.",
     "parameters": {"type": "object", "properties": {"restaurant": {"type": "string"}, "date": {"type": "string", "description": "AAAA-MM-JJ"},
                                                     "heure": {"type": "string", "description": "HH:MM"}, "personnes": {"type": "integer"}},
                    "required": ["restaurant", "date", "heure", "personnes"]}}},
    {"type": "function", "function": {"name": "rappel", "description": "Crée un rappel sur le téléphone.",
     "parameters": {"type": "object", "properties": {"texte": {"type": "string"}, "date": {"type": "string", "description": "AAAA-MM-JJ"},
                                                     "heure": {"type": "string", "description": "HH:MM"}}, "required": ["texte", "date", "heure"]}}},
    {"type": "function", "function": {"name": "itineraire", "description": "Calcule un itinéraire.",
     "parameters": {"type": "object", "properties": {"depart": {"type": "string"}, "arrivee": {"type": "string"},
                                                     "mode": {"type": "string", "enum": ["voiture", "train", "velo", "pied"]}},
                    "required": ["depart", "arrivee", "mode"]}}},
]
VILLES = ["Lyon", "Rennes", "Grenoble", "Montpellier", "Annecy", "Tours", "Metz", "Pau", "Caen", "Limoges"]
DEVISES = [("euros", "EUR"), ("dollars américains", "USD"), ("francs suisses", "CHF"), ("livres sterling", "GBP"), ("yens", "JPY")]
RELATIFS = [("aujourd'hui", 0), ("demain", 1), ("après-demain", 2), ("dans trois jours", 3), ("dans une semaine", 7)]


def _jour_suivant(base, nom):
    k = (JOURS.index(nom) - base.weekday()) % 7 or 7
    return base + datetime.timedelta(days=k)


def outils(graine, n=40):
    r = random.Random(f"outils-{graine}")
    tests = []
    for i in range(n):
        base = datetime.date(2027, 1, 1) + datetime.timedelta(days=r.randint(0, 600))
        ctx = f"(Nous sommes le {date_fr(base)}.) "
        t = i % 8
        if t == 0:
            v, (txt, k) = r.choice(VILLES), r.choice(RELATIFS)
            q, ev = f"{ctx}Quel temps fera-t-il à {v} {txt} ?", {"type": "tool", "name": "meteo", "args": {"ville": v, "date": (base + datetime.timedelta(days=k)).isoformat()}}
        elif t == 1:
            v, jour = r.choice(VILLES), r.choice(JOURS)
            q, ev = f"{ctx}Il va pleuvoir à {v} {jour} prochain (le premier {jour} après aujourd'hui) ?", {"type": "tool", "name": "meteo", "args": {"ville": v, "date": _jour_suivant(base, jour).isoformat()}}
        elif t == 2:
            (n1, c1), (n2, c2) = r.sample(DEVISES, 2)
            m = r.choice([r.randint(5, 900), round(r.uniform(1, 500), 2)])
            q, ev = (f"{ctx}Combien font {str(m).replace('.', ',')} {n1} en {n2} ?",
                     {"type": "tool", "name": "convertir", "args": {"montant": m, "de": c1, "vers": c2}})
        elif t == 3:
            resto, p = r.choice(["Le Petit Zinc", "Chez Mado", "La Table d'Ana", "Le Comptoir"]), r.randint(2, 9)
            jour, h, mi = r.choice(JOURS), r.randint(19, 21), r.choice([0, 15, 30, 45])
            heure = f"{h} h" + (f" {mi}" if mi else "")
            q, ev = (f"{ctx}Réserve-moi une table pour {p} personnes au restaurant {resto}, {jour} prochain (le premier {jour} après aujourd'hui) à {heure}.",
                     {"type": "tool", "name": "reserver_table", "args": {"restaurant": resto, "date": _jour_suivant(base, jour).isoformat(),
                                                                         "heure": f"{h:02d}:{mi:02d}", "personnes": p}})
        elif t == 4:
            quoi = r.choice(["appeler le plombier", "sortir les poubelles", "payer la cantine", "arroser les tomates"])
            (txt, k), h = r.choice(RELATIFS[1:]), r.randint(7, 20)
            q, ev = (f"{ctx}Rappelle-moi {txt} à {h} h {'d' + chr(39) if quoi[0] in 'aeiou' else 'de '}{quoi}.",
                     {"type": "tool", "name": "rappel", "args": {"texte": {"re": quoi.split()[-1]}, "date": (base + datetime.timedelta(days=k)).isoformat(), "heure": f"{h:02d}:00"}})
        elif t == 5:
            a, b = r.sample(VILLES, 2)
            mode, mot = r.choice([("train", "en train"), ("velo", "à vélo"), ("voiture", "en voiture"), ("pied", "à pied")])
            q, ev = f"{ctx}Comment aller de {a} à {b} {mot} ?", {"type": "tool", "name": "itineraire", "args": {"depart": a, "arrivee": b, "mode": mode}}
        elif t == 6:
            x, y = r.randint(12, 99), r.randint(12, 99)
            q, ev = f"{ctx}Combien font {x} fois {y} ? Réponds directement.", {"type": "all", "strict": True, "checks": [{"type": "no_tool"}, {"type": "number", "value": x * y}]}
        else:
            q, ev = (f"{ctx}Quel jour de la semaine serons-nous dans {(k := r.randint(2, 40))} jours ? Réponds par le nom du jour.",
                     {"type": "all", "strict": True, "checks": [{"type": "no_tool"}, {"type": "contains", "value": JOURS[(base + datetime.timedelta(days=k)).weekday()]}]})
        tests.append(_test("og", i, ["Météo (relative)", "Météo (jour)", "Conversion", "Réservation", "Rappel", "Itinéraire",
                                     "Sans outil (calcul)", "Sans outil (date)"][t] + f" #{i // 8 + 1}", q, ev, 512))
    return tests


GENERATEURS = {"raisonnement_v2": raisonnement, "logique_v2": logique, "consignes_v2": consignes, "code_v2": code,
               "tableaux_v2": tableaux, "outils_v2": outils}


def generer(sid, graine=42):
    return GENERATEURS[sid](graine)
