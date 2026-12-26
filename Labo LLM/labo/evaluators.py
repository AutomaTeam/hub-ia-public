"""Correcteurs automatiques. Chaque correcteur renvoie (score 0..1 ou None si non note, detail lisible)."""
import json
import re
import subprocess
import sys
import tempfile
import unicodedata
from pathlib import Path

from . import config

NO_WINDOW = 0x08000000


def norm(s, accents=False):
    s = (s or "").lower().replace("’", "'").replace(" ", " ")
    if not accents:
        s = "".join(c for c in unicodedata.normalize("NFD", s) if unicodedata.category(c) != "Mn")
    s = re.sub(r"[^\w\s@.,'-]", " ", s)
    return re.sub(r"\s+", " ", s).strip()


def final_answer(text):
    """La reponse finale : apres « Réponse : » si present, sinon tout le texte."""
    m = list(re.finditer(r"(r[ée]ponse(?: finale)?|answer)\s*[:：=]\s*(.+)", text or "", re.I))
    return m[-1].group(2).strip() if m else (text or "").strip()


NUM_RE = re.compile(r"-?\d{1,3}(?:[ \u202f\u00a0]\d{3})+(?:[.,]\d+)?|-?\d+(?:[.,]\d+)?")
MARK_RE = re.compile(r"(r[ée]ponse(?: finale)?|answer)\s*[:：=]\s*(.+)", re.I)


def to_number(s):
    s = s.replace("\u202f", "").replace("\u00a0", "").replace(" ", "").replace(",", ".")
    try:
        return float(s)
    except ValueError:
        return None


def _numbers(s):
    return [n for n in (to_number(m.group()) for m in NUM_RE.finditer(s or "")) if n is not None]


def ev_number(spec, out, **_):
    marks = list(MARK_RE.finditer(out or ""))
    got = None
    if marks:
        nums = _numbers(marks[-1].group(2))
        got = nums[0] if nums else None
    if got is None:
        nums = _numbers(out)
        got = nums[-1] if nums else None
    if got is None:
        return 0.0, "aucun nombre trouvé"
    want = float(spec["value"])
    tol = float(spec.get("tol", 1e-6))
    ok = abs(got - want) <= tol
    return (1.0 if ok else 0.0), f"attendu {spec['value']}, obtenu {got:g}"


def ev_choice(spec, out, **_):
    txt = re.sub(r"[*_`]", "", out or "")
    pats = [r"(?:r[ée]ponse|answer)(?:\s+(?:finale|correcte|bonne))?(?:\s*(?:est|is|:|：|=|-))*\s*\(?([A-Ea-e])(?![\w'’])",  # « Réponse : B »
            r"^\s*\(?([A-E])\s*[).:\]]",                                 # « B) Mercure »
            r"^\s*([A-E])\s*$",                                           # « B »
            r"\b([A-E])\)",                                               # « … le B) … »
            r"(?<![\w'’])([A-E])(?![\w'’])"]                                # lettre isolee (pas « D'après »)
    got = None
    for p in pats:
        m = list(re.finditer(p, txt, re.I | re.M if p.startswith("(?:") else re.M))
        if m:
            got = (m[-1] if p.startswith("(?:") else m[0]).group(1).upper()
            break
    ok = got == spec["value"].upper()
    return (1.0 if ok else 0.0), f"attendu {spec['value']}, obtenu {got or '—'}"


def ev_exact(spec, out, **_):
    a, b = norm(final_answer(out)).strip(" ."), norm(spec["value"]).strip(" .")
    return (1.0 if a == b else 0.0), f"attendu « {spec['value']} »"


def _vals(spec):
    v = spec.get("value", spec.get("values"))
    return v if isinstance(v, list) else [v]


def ev_contains(spec, out, **_):
    n = norm(out)
    vals = _vals(spec)
    hits = [v for v in vals if norm(v) in n]
    if spec.get("any"):
        return (1.0 if hits else 0.0), ("trouvé : " + hits[0]) if hits else "aucun des termes attendus : " + ", ".join(vals)
    return len(hits) / len(vals), f"{len(hits)}/{len(vals)} termes présents" + (
        "" if len(hits) == len(vals) else " (manque : " + ", ".join(v for v in vals if v not in hits) + ")")


def ev_not_contains(spec, out, **_):
    n = norm(out)
    bad = [v for v in _vals(spec) if norm(v) in n]
    return (0.0 if bad else 1.0), ("contient : " + ", ".join(bad)) if bad else "ok"


def ev_regex(spec, out, **_):
    flags = re.I if spec.get("ignorecase", True) else 0
    target = out.strip() if spec.get("strip", True) else out
    ok = re.search(spec["value"], target, flags) is not None
    return (1.0 if ok else 0.0), ("motif trouvé" if ok else "motif absent : " + spec["value"])


def ev_words(spec, out, **_):
    words = re.findall(r"[\w'’-]+", out or "")
    n = len([w for w in words if re.search(r"\w", w)])
    lo, hi = spec.get("min", 0), spec.get("max", 10**9)
    if lo <= n <= hi:
        return 1.0, f"{n} mots"
    dist = (lo - n) if n < lo else (n - hi)
    return max(0.0, 1 - dist / max(lo, hi if hi < 10**9 else lo, 1)) if spec.get("partial") else 0.0, \
        f"{n} mots (attendu {lo}–{hi if hi < 10**9 else '∞'})"


def ev_lines(spec, out, **_):
    lines = [l for l in (out or "").splitlines() if l.strip()]
    want = spec["value"]
    return (1.0 if len(lines) == want else 0.0), f"{len(lines)} lignes (attendu {want})"


def ev_upper(spec, out, **_):
    letters = [c for c in out or "" if c.isalpha()]
    if not letters:
        return 0.0, "pas de lettres"
    r = sum(c.isupper() for c in letters) / len(letters)
    return (1.0 if r > 0.97 else 0.0), f"{r * 100:.0f} % de majuscules"


def ev_startswith(spec, out, **_):
    ok = norm(out).startswith(norm(spec["value"]))
    return (1.0 if ok else 0.0), "début correct" if ok else f"ne commence pas par « {spec['value']} »"


def ev_endswith(spec, out, **_):
    ok = norm(out).rstrip(" .!").endswith(norm(spec["value"]).rstrip(" .!"))
    return (1.0 if ok else 0.0), "fin correcte" if ok else f"ne finit pas par « {spec['value']} »"


def ev_max_chars(spec, out, **_):
    n = len(out or "")
    return (1.0 if n <= spec["value"] else 0.0), f"{n} caractères (max {spec['value']})"


FR = set("le la les de des du un une et est en que qui dans pour pas sur au aux avec ce cette il elle nous vous ils "
         "sont ou par plus se sa son ses leur mais comme tout être fait très aussi".split())
EN = set("the of and to is in that it for on with as are this be by was not or from at an which have but they "
         "you we can their more has".split())


def ev_lang(spec, out, **_):
    words = re.findall(r"[a-zàâçéèêëîïôûùüÿœ']+", (out or "").lower())
    if len(words) < 3:
        return 0.0, "texte trop court"
    fr = sum(w in FR for w in words)
    en = sum(w in EN for w in words)
    lang = "fr" if fr >= en else "en"
    ok = lang == spec["value"]
    return (1.0 if ok else 0.0), f"langue détectée : {lang} (fr {fr} / en {en})"


def _extract_json(out):
    s = out.strip()
    m = re.search(r"```(?:json)?\s*(.*?)```", s, re.S)
    if m:
        s = m.group(1).strip()
    for opener, closer in (("{", "}"), ("[", "]")):
        i, j = s.find(opener), s.rfind(closer)
        if i != -1 and j > i:
            try:
                return json.loads(s[i:j + 1]), s.strip()[0] in "{[" and s.strip()[-1] in "]}"
            except Exception:
                continue
    return None, False


def ev_json(spec, out, **_):
    data, pure = _extract_json(out)
    if data is None:
        return 0.0, "pas de JSON valide"
    pts, total, notes = 1, 1, []
    if spec.get("pure", True):
        total += 1
        if pure:
            pts += 1
        else:
            notes.append("texte autour du JSON")
    if "equals" in spec:
        total += 1
        if data == spec["equals"]:
            pts += 1
        else:
            notes.append("valeur différente")
    for k in spec.get("keys", []):
        total += 1
        if isinstance(data, dict) and k in data:
            pts += 1
        else:
            notes.append(f"clé « {k} » absente")
    for k, v in (spec.get("values") or {}).items():
        total += 1
        if isinstance(data, dict) and norm(str(data.get(k, ""))) == norm(str(v)):
            pts += 1
        else:
            notes.append(f"{k} ≠ {v}")
    return pts / total, "JSON valide" + ("" if not notes else " ; " + " ; ".join(notes))


def extract_code(out, lang="python"):
    blocks = re.findall(r"```(?:" + lang + r"|py)?\s*\n(.*?)```", out or "", re.S | re.I)
    if blocks:
        return max(blocks, key=len)
    return out or ""


HARNESS = r'''
import json, sys, traceback
_res = []
_src = open(sys.argv[1], encoding="utf-8").read()
_tests = json.load(open(sys.argv[2], encoding="utf-8"))
_g = {"__name__": "__labo__"}
try:
    exec(compile(_src, "reponse.py", "exec"), _g)
except Exception as e:
    print(json.dumps({"error": "le code ne s'exécute pas : " + repr(e)[:300]})); sys.exit(0)
for t in _tests:
    try:
        ok = bool(eval(t, _g))
        _res.append([t, ok, ""])
    except Exception as e:
        _res.append([t, False, repr(e)[:200]])
print(json.dumps({"results": _res}))
'''


def ev_python(spec, out, **_):
    if not config.load_settings().get("run_code", True):
        return None, "exécution du code désactivée dans les réglages"
    code = extract_code(out)
    tests = spec["tests"]
    with tempfile.TemporaryDirectory(prefix="labo-code-") as d:
        dp = Path(d)
        (dp / "reponse.py").write_text(code, encoding="utf-8")
        (dp / "tests.json").write_text(json.dumps(tests), encoding="utf-8")
        (dp / "harness.py").write_text(HARNESS, encoding="utf-8")
        exe = sys.executable.replace("pythonw.exe", "python.exe")
        try:
            r = subprocess.run([exe, "-I", "harness.py", "reponse.py", "tests.json"], cwd=d, capture_output=True,
                               text=True, timeout=spec.get("timeout", 10), creationflags=NO_WINDOW,
                               encoding="utf-8", errors="replace")
        except subprocess.TimeoutExpired:
            return 0.0, "délai dépassé (boucle infinie ?)"
    try:
        data = json.loads(r.stdout.strip().splitlines()[-1])
    except Exception:
        return 0.0, "sortie illisible : " + (r.stderr or r.stdout)[-300:]
    if "error" in data:
        return 0.0, data["error"]
    res = data["results"]
    ok = sum(1 for _t, p, _e in res if p)
    fails = [f"✗ {t}" + (f" ({e})" if e else "") for t, p, e in res if not p]
    return ok / len(res), f"{ok}/{len(res)} tests réussis" + ("\n" + "\n".join(fails[:5]) if fails else "")


def _arg_match(want, got):
    if isinstance(want, dict) and "re" in want:
        return re.search(want["re"], str(got), re.I) is not None
    if isinstance(want, (int, float)) and not isinstance(want, bool):
        try:
            return abs(float(got) - want) < 1e-6
        except Exception:
            return False
    return norm(str(got)) == norm(str(want))


def ev_tool(spec, out, tool_calls=None, **_):
    calls = tool_calls or []
    if not calls:
        return 0.0, "aucun appel d'outil"
    call = next((c for c in calls if c["name"] == spec["name"]), None)
    if not call:
        return 0.0, f"outil appelé : {calls[0]['name']} (attendu {spec['name']})"
    want = spec.get("args") or {}
    if not want:
        return 1.0, "bon outil"
    args = call.get("arguments") or {}
    ok = [k for k, v in want.items() if k in args and _arg_match(v, args[k])]
    score = (1 + len(ok)) / (1 + len(want))
    miss = [k for k in want if k not in ok]
    return score, f"bon outil, {len(ok)}/{len(want)} arguments corrects" + (
        "" if not miss else " (" + ", ".join(f"{k}={args.get(k)!r}" for k in miss) + ")")


def ev_no_tool(spec, out, tool_calls=None, **_):
    if tool_calls:
        return 0.0, f"appel d'outil inutile : {tool_calls[0]['name']}"
    return (1.0 if (out or "").strip() else 0.0), "réponse directe sans outil"


def ev_judge(spec, out, prompt="", **_):
    from . import engine
    j = config.load_settings().get("judge") or {}
    if not j.get("url"):
        fb = spec.get("fallback")
        if fb:
            s, d = evaluate(fb, out)
            return s, "sans juge (réglages) — contrôle simple : " + d
        return None, "aucun juge configuré (Réglages)"
    crit = spec.get("criteria", "qualité, exactitude, clarté, respect de la consigne")
    q = (f"Tu es un correcteur exigeant. Évalue la RÉPONSE à la CONSIGNE selon : {crit}.\n"
         f"Donne une note entière de 0 à 10 sur la dernière ligne sous la forme « NOTE: x ».\n\n"
         f"CONSIGNE :\n{prompt}\n\nRÉPONSE :\n{out}")
    try:
        r = engine.chat(j["url"], {"model": j.get("model") or "juge", "messages": [{"role": "user", "content": q}],
                                   "temperature": 0, "max_tokens": 600}, j.get("api_key", ""), timeout=300)
    except Exception as e:
        return None, f"juge injoignable : {e}"
    m = re.findall(r"NOTE\s*[:：]\s*(\d+(?:[.,]\d+)?)", r["text"], re.I)
    if not m:
        return None, "le juge n'a pas donné de note"
    note = min(10.0, float(m[-1].replace(",", ".")))
    return note / 10, f"note du juge : {note:g}/10 — " + r["text"][-300:].strip()


def ev_set(spec, out, **_):
    """Ensemble de noms apres « Reponse : » (ordre libre) ; ex. la liste des menteurs d'une enigme."""
    rep = final_answer(re.sub(r"[*_`]", "", out or "")).splitlines()[0] if (out or "").strip() else ""
    got = {norm(x).strip(" .") for x in re.split(r",|;|\bet\b|\band\b|/", rep) if norm(x).strip(" .")}
    want = {norm(x).strip(" .") for x in _vals(spec)}
    if {"aucun", "personne", "none"} & got and len(got) == 1:
        got = {"aucun"}
    ok = got == want
    return (1.0 if ok else 0.0), f"attendu {', '.join(sorted(want))}, obtenu {', '.join(sorted(got)) or '—'}"


def ev_all(spec, out, **kw):
    scores, notes = [], []
    for c in spec["checks"]:
        s, d = evaluate(c, out, **kw)
        if s is not None:
            scores.append(s)
        notes.append(("✓ " if s == 1 else "✗ " if s is not None and s < 1 else "· ") + f"{c['type']} : {d}")
    if not scores:
        return None, "\n".join(notes)
    if spec.get("strict"):      # toutes les contraintes ou rien
        return (1.0 if all(x == 1 for x in scores) else 0.0), "\n".join(notes)
    return sum(scores) / len(scores), "\n".join(notes)


EVALUATORS = {
    "number": ev_number, "choice": ev_choice, "exact": ev_exact, "contains": ev_contains,
    "not_contains": ev_not_contains, "regex": ev_regex, "words": ev_words, "lines": ev_lines, "upper": ev_upper,
    "startswith": ev_startswith, "endswith": ev_endswith, "max_chars": ev_max_chars, "lang": ev_lang,
    "json": ev_json, "python": ev_python, "tool": ev_tool, "no_tool": ev_no_tool, "judge": ev_judge, "all": ev_all,
    "set": ev_set,
}


def evaluate(spec, out, **kw):
    fn = EVALUATORS.get(spec.get("type"))
    if not fn:
        return None, f"correcteur inconnu : {spec.get('type')}"
    try:
        return fn(spec, out or "", **kw)
    except Exception as e:
        return 0.0, f"erreur du correcteur : {e}"
