"""Verifie les suites generees v2 du Labo (labo/generateurs.py) : volume, determinisme, reponses justes, et qu'une
bonne reponse est bien acceptee par le correcteur (et une mauvaise refusee).
python -B -m unittest Tests.test_generateurs  (depuis HUB IA)"""
import datetime
import json
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Labo LLM"))
from labo import evaluators as E  # noqa: E402
from labo import generateurs as G  # noqa: E402
from labo import suites as S  # noqa: E402

GRAINES = (42, 7, 2027)


def note(test, sortie, appels=None):
    return E.evaluate(test["eval"], sortie, tool_calls=appels, prompt=test["prompt"])[0]


class Volume(unittest.TestCase):
    def test_tailles_ids_uniques_et_determinisme(self):
        mini = {"raisonnement_v2": 40, "logique_v2": 40, "consignes_v2": 40, "code_v2": 40, "tableaux_v2": 20, "outils_v2": 40}
        for sid, n in mini.items():
            with self.subTest(sid=sid):
                a, b, c = G.generer(sid, 42), G.generer(sid, 42), G.generer(sid, 43)
                self.assertGreaterEqual(len(a), n)
                self.assertEqual(len({t["id"] for t in a}), len(a))
                self.assertEqual(json.dumps(a, sort_keys=True), json.dumps(b, sort_keys=True))
                self.assertNotEqual(json.dumps(a, sort_keys=True), json.dumps(c, sort_keys=True))
                self.assertIn(sid, {s["id"] for s in S.all_suites()})


class Raisonnement(unittest.TestCase):
    def test_bonne_et_mauvaise_reponse(self):
        for g in GRAINES:
            for t in G.generer("raisonnement_v2", g):
                v = t["eval"]["value"]
                bon = ("Je calcule.\nRéponse : " + (str(v).replace(".", ",") if isinstance(v, float) else str(v)))
                self.assertEqual(note(t, bon), 1.0, t["prompt"])
                self.assertEqual(note(t, "Réponse : %s" % (v + 1)), 0.0)

    def test_reponses_plausibles(self):
        for t in G.generer("raisonnement_v2", 42):
            v = t["eval"]["value"]
            self.assertGreaterEqual(v, 0, t["prompt"])
            self.assertEqual(round(v, 2), v)


class Logique(unittest.TestCase):
    def test_reponses(self):
        for g in GRAINES:
            for t in G.generer("logique_v2", g):
                attendus = t["eval"]["value"]
                bon = "Raisonnement...\nRéponse : " + ", ".join(reversed(attendus))
                self.assertEqual(note(t, bon), 1.0, (t["prompt"], attendus))
                self.assertEqual(note(t, "Réponse : " + ", ".join(attendus + ["Zorglub"])), 0.0)

    def test_file_d_attente_solution_unique_et_juste(self):
        """Resout chaque enigme de file d'attente en relisant les indices en francais."""
        import itertools
        for t in G.generer("logique_v2", 42):
            if "guichet" not in t["prompt"]:
                continue
            noms = re.search(r"derrière\) : (.+)\.\nIndices", t["prompt"])[1].split(", ")
            indices = re.findall(r"^- (.+)$", t["prompt"], re.M)
            k = int(re.search(r"Qui est en position (\d+)", t["prompt"])[1]) - 1
            n = len(noms)

            def vrai(P, x):
                m = re.match(r"(\w+) est juste devant (\w+)\.", x)
                if m: return P[m[1]] + 1 == P[m[2]]
                m = re.match(r"(\w+) est quelque part devant (\w+)\.", x)
                if m: return P[m[1]] < P[m[2]]
                m = re.match(r"(\w+) est quelque part derrière (\w+)\.", x)
                if m: return P[m[1]] > P[m[2]]
                m = re.match(r"(\w+) n'est pas en position (\d+)\.", x)
                if m: return P[m[1]] != int(m[2]) - 1
                m = re.match(r"(\w+) et (\w+) ne sont pas côte à côte\.", x)
                if m: return abs(P[m[1]] - P[m[2]]) > 1
                m = re.match(r"(\w+) et (\w+) sont côte à côte\.", x)
                if m: return abs(P[m[1]] - P[m[2]]) == 1
                m = re.match(r"(\w+) est quelque part entre (\w+) et (\w+)\.", x)
                if m: return min(P[m[2]], P[m[3]]) < P[m[1]] < max(P[m[2]], P[m[3]])
                m = re.match(r"(\w+) est à une extrémité de la file\.", x)
                if m: return P[m[1]] in (0, n - 1)
                m = re.match(r"(\w+) n'est à aucune extrémité de la file\.", x)
                if m: return 0 < P[m[1]] < n - 1
                m = re.match(r"Il y a exactement (\d+) personnes? entre (\w+) et (\w+)\.", x)
                if m: return abs(P[m[2]] - P[m[3]]) == int(m[1]) + 1
                raise AssertionError("indice inconnu : " + x)

            sols = [p for p in itertools.permutations(noms) if all(vrai(dict(zip(p, range(n))), x) for x in indices)]
            self.assertEqual(len(sols), 1, t["prompt"])
            self.assertEqual([sols[0][k]], t["eval"]["value"])


class Consignes(unittest.TestCase):
    def test_une_mauvaise_reponse_est_refusee(self):
        for t in G.generer("consignes_v2", 42):
            self.assertEqual(note(t, "Bonjour, voici ma réponse, avec des virgules, très longue, vraiment."), 0.0, t["prompt"])

    def test_bonnes_reponses_construites(self):
        """Pour chaque type de consigne, construit une reponse conforme a partir de l'enonce."""
        for g in GRAINES:
            for t in G.generer("consignes_v2", g):
                p = t["prompt"]
                if m := re.search(r"exactement (\d+) conseils .* commençant par « (\w+) : »", p):
                    rep = "\n".join(f"{m[2]} : conseil numéro {i}" for i in range(int(m[1])))
                elif m := re.search(r"de (\d+) à (\d+) mots, sans jamais utiliser le mot « (\w+) », et termine par le mot « (\w+) »", p):
                    rep = " ".join(["mot"] * (int(m[1]) + 2)) + " " + m[4] + "."
                elif m := re.search(r"MAJUSCULES, de (\d+) à (\d+) mots", p):
                    rep = " ".join(["SOLEIL"] * int(m[1]))
                elif "objet JSON" in p:
                    rep = json.dumps(t["eval"]["checks"][0]["equals"], ensure_ascii=False)
                elif m := re.search(r"commence par « ([^»]+) »\. Le texte doit contenir les mots « (\w+) », « (\w+) » et « (\w+) »", p):
                    rep = f"{m[1]} la {m[2]} revient. Le {m[3]} aussi. Et la {m[4]}."
                elif "ordre alphabétique" in p:
                    mots = p.split("ligne : ")[1].rstrip(".").split(", ")
                    ordre = sorted(mots, key=lambda x: x.replace("é", "e"))
                    rep = "\n".join(f"{i + 1}. {w}" for i, w in enumerate(ordre))
                elif m := re.search(r"in (\d+) to (\d+) words", p):
                    rep = " ".join((["the people and the hills are calm for them"] * 10))
                    rep = " ".join(rep.split()[:int(m[1]) + 1]) + "."
                elif m := re.search(r"exactement (\d+) phrases", p):
                    rep = "\n".join("Une phrase simple et calme." for _ in range(int(m[1])))
                else:
                    self.fail("consigne non reconnue : " + p)
                self.assertEqual(note(t, rep), 1.0, (p, rep, E.evaluate(t["eval"], rep)[1]))


class Code(unittest.TestCase):
    def test_tests_coherents_avec_une_solution_ecrite_a_la_main(self):
        """Solutions ecrites d'apres les ENONCES (pas d'apres le generateur) : verifie que l'enonce suffit."""
        for g in GRAINES:
            for t in G.generer("code_v2", g):
                code = SOLUTIONS[t["title"].split(" #")[0]](t["prompt"])
                s, d = E.evaluate(t["eval"], "```python\n" + code + "\n```")
                self.assertEqual(s, 1.0, (t["prompt"], d))
                s, _ = E.evaluate(t["eval"], "```python\ndef rien(*a):\n    return None\n```")
                self.assertEqual(s, 0.0)


def _sol_somme(p):
    a, b = re.search(r"division par (\d+) vaut (\d+)", p).groups()
    return f"def somme_filtree(l):\n    return sum(x for x in l if x % {a} == {b})"


def _sol_rle(p):
    avant = "« 3a2b »" in p
    expr = "f'{len(g)}{c}'" if avant else "f'{c}{len(g)}'"
    return ("import itertools\ndef compresser(s):\n    out = ''\n    for c, g in itertools.groupby(s):\n        g = list(g)\n"
            f"        out += {expr}\n    return out")


def _sol_rotation(p):
    droite = "vers la droite" in p
    return ("def rotation(l, k):\n    l = list(l)\n    if not l: return []\n    k %= len(l)\n" +
            ("    return l[len(l)-k:] + l[:len(l)-k]" if droite else "    return l[k:] + l[:k]"))


def _sol_fusion(p):
    colles = "sont aussi fusionnés" in p
    cond = "a <= out[-1][1]" if colles else "a < out[-1][1]"
    return ("def fusionner(iv):\n    out = []\n    for a, b in sorted(map(list, iv)):\n"
            f"        if out and {cond}:\n            out[-1][1] = max(out[-1][1], b)\n        else:\n            out.append([a, b])\n    return out")


def _sol_cle(p):
    p1, p2, m = re.search(r"multiplie le 1er par (\d+), le 2e par (\d+).*division de la somme par (\d+)", p).groups()
    return (f"def cle_controle(s):\n    ch = [int(c) for c in s if c.isdigit()]\n"
            f"    return sum(c * ({p1} if i % 2 == 0 else {p2}) for i, c in enumerate(ch)) % {m}")


def _sol_cesar(p):
    return ("def cesar(s, k):\n    o = ''\n    for c in s:\n        if 'a' <= c <= 'z': o += chr((ord(c) - 97 + k) % 26 + 97)\n"
            "        elif 'A' <= c <= 'Z': o += chr((ord(c) - 65 + k) % 26 + 65)\n        else: o += c\n    return o")


def _sol_freq(p):
    return ("import re\nfrom collections import Counter\ndef plus_frequents(t, k):\n    c = Counter(re.findall(r'[^\\W\\d_]+', t.lower()))\n"
            "    return [m for m, _ in sorted(c.items(), key=lambda x: (-x[1], x[0]))[:k]]")


def _sol_aplatir(p):
    d = re.search(r"sur (\d+) niveau", p)[1]
    return ("def aplatir(l, p=%s):\n    out = []\n    for x in l:\n        if isinstance(x, list) and p > 0: out.extend(aplatir(x, p - 1))\n"
            "        else: out.append(x)\n    return out" % d)


def _sol_equilibre(p):
    paires = {"les parenthèses et les crochets": "()[]", "les parenthèses et les accolades": "(){}",
              "les parenthèses, les crochets et les accolades": "()[]{}"}
    s = next(v for k, v in paires.items() if "True si " + k + " du texte" in p)
    return (f"def equilibre(t):\n    o, f = {s[0::2]!r}, {s[1::2]!r}\n    pile = []\n    for c in t:\n        if c in o: pile.append(c)\n"
            "        elif c in f:\n            if not pile or o.index(pile.pop()) != f.index(c): return False\n    return not pile")


def _sol_jours(p):
    inclus = "les deux dates comprises" in p
    return ("import datetime\ndef jours_ouvres(a, b):\n    d1, d2 = datetime.date.fromisoformat(a), datetime.date.fromisoformat(b)\n"
            "    n = 0\n    d = d1\n    while d <= d2:\n" +
            ("        if d.weekday() < 5: n += 1\n" if inclus else "        if d.weekday() < 5 and d not in (d1, d2): n += 1\n") +
            "        d += datetime.timedelta(days=1)\n    return n")


SOLUTIONS = {"somme_filtree": _sol_somme, "compresser": _sol_rle, "rotation": _sol_rotation, "fusionner": _sol_fusion,
             "cle_controle": _sol_cle, "cesar": _sol_cesar, "plus_frequents": _sol_freq, "aplatir": _sol_aplatir,
             "equilibre": _sol_equilibre, "jours_ouvres": _sol_jours}


class Tableaux(unittest.TestCase):
    def test_recalcul_depuis_le_texte(self):
        for t in G.generer("tableaux_v2", 42):
            lignes = re.findall(r"^(R\d+) \| v(\d+) \| (\w+) \| (\d+)$", t["prompt"], re.M)
            ret = {}
            for i, v, st, val in lignes:
                if st == "OK" and (i not in ret or int(v) > ret[i][0]):
                    ret[i] = (int(v), int(val))
            if m := re.search(r"pour : ([R\d, ]+) \?", t["prompt"]):
                rep = sum(ret[c][1] for c in m[1].split(", "))
            else:
                seuil = int(re.search(r"supérieure à (\d+)", t["prompt"])[1])
                rep = sum(1 for _, val in ret.values() if val > seuil)
            self.assertEqual(rep, t["eval"]["value"])


class Outils(unittest.TestCase):
    def test_bon_appel_accepte(self):
        for g in GRAINES:
            for t in G.generer("outils_v2", g):
                ev = t["eval"]
                if ev["type"] == "tool":
                    args = {k: (v if not isinstance(v, dict) else "rappel : " + v["re"]) for k, v in ev["args"].items()}
                    self.assertEqual(note(t, "", [{"name": ev["name"], "arguments": args}]), 1.0, t["prompt"])
                    self.assertLess(note(t, "", [{"name": ev["name"], "arguments": {}}]), 1.0)
                else:
                    attendu = ev["checks"][1]["value"]
                    self.assertEqual(note(t, f"Réponse : {attendu}"), 1.0, t["prompt"])
                    self.assertEqual(note(t, f"Réponse : {attendu}", [{"name": "meteo", "arguments": {}}]), 0.0)

    def test_dates_relatives(self):
        for t in G.generer("outils_v2", 42):
            m = re.search(r"Nous sommes le \w+ (\d+) (\w+) (\d+)", t["prompt"])
            base = datetime.date(int(m[3]), G.MOIS.index(m[2]) + 1, int(m[1]))
            d = t["eval"].get("args", {}).get("date")
            if d and "demain" in t["prompt"] and "après" not in t["prompt"]:
                self.assertEqual(datetime.date.fromisoformat(d), base + datetime.timedelta(days=1))
            if d and "prochain" in t["prompt"]:
                self.assertGreater(datetime.date.fromisoformat(d), base)
                self.assertLessEqual((datetime.date.fromisoformat(d) - base).days, 7)


if __name__ == "__main__":
    unittest.main()
