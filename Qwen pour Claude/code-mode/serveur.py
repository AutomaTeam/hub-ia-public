"""Code Mode du Hub. Transport MCP stdio, données locales en lecture seule."""
import base64
import contextlib
import json
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import sys
import unicodedata

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "Données"
RUNTIME = DATA / "CodeMode"
VERSION = "1.0.0"
MAX_LINE = 256 * 1024
MAX_RESULT = 8192
CATALOG = [
    "hub.models() → modèles installés / installed models [{alias, name, quant, bytes}].",
    "hub.runs() → 200 derniers essais / benchmark runs [{id, model, status, quant, score, passed, tests, tps, ttft, ctx, threads, ngl, suites}]. Scores sur 100, ttft en secondes.",
    "hub.run(id) → résumé d'un essai par numéro, ou null.",
    "hub.tests(id) → exercices d'un essai [{suite, test, score, passed, tps, ttft, tokens}]. Score sur 1. Les 5000 exercices les plus récents sont disponibles.",
    "hub.compare(a,b) → compare deux essais par numéro. Renvoie leurs résumés et les tests communs dont les scores diffèrent.",
    "hub.stats(numbers) → statistiques / statistics {count, min, max, mean, median} sur les valeurs numériques.",
    "data → données JSON facultatives de execute. Exemple : return hub.stats(data.map(x => x.prix));",
]
TOOLS = [
    {"name": "search", "description": "Find Code Mode JS functions for local Hub models, test results and statistics. Empty query lists all.",
     "inputSchema": {"type": "object", "properties": {"query": {"type": "string", "maxLength": 120}}, "additionalProperties": False}},
    {"name": "execute", "description": "Run a synchronous JavaScript function body locally. Use return. Example: return hub.runs().slice(0,2); Optional JSON input is data. No files, shell, network or imports.",
     "inputSchema": {"type": "object", "properties": {"code": {"type": "string", "maxLength": 12000},
                     "data": {"description": "Optional JSON value"}}, "required": ["code"], "additionalProperties": False}},
]
CAPTURE = os.getenv("HUB_CAPTURE") == "1"
AUDIT = os.getenv("HUB_AUDIT") == "1"
if AUDIT:
    TOOLS.append({"name": "audit", "description": "Check layout of a local HTTP project page. Returns measured overflow, clipping, target sizes, broken images and, when supported, the screenshot. Use before and after requested UI edits.",
                  "inputSchema": {"type": "object", "properties": {
                      "url": {"type": "string", "maxLength": 1024},
                      "width": {"type": "integer", "minimum": 320, "maximum": 1920},
                      "height": {"type": "integer", "minimum": 320, "maximum": 1440}},
                      "required": ["url"], "additionalProperties": False}})
if CAPTURE:
    TOOLS.append({"name": "capture", "description": "On user request, show a screenshot of a local project page (HTTP localhost or 127.0.0.1 with port). Fresh Edge viewport, no desktop. Same-origin GET only.",
                  "inputSchema": {"type": "object", "properties": {
                      "url": {"type": "string", "maxLength": 2048},
                      "width": {"type": "integer", "minimum": 320, "maximum": 1920},
                      "height": {"type": "integer", "minimum": 320, "maximum": 1440}},
                      "required": ["url"], "additionalProperties": False}})

MINI = False
if os.getenv("HUB_MINI_AGENTS") == "1" and sys.argv[1:] != ["--worker"]:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import mini_agents
    if mini_agents.available():
        MINI = True
        auto_mini = os.getenv("HUB_MINI_AUTO") == "1"
        tool_mini = dict(mini_agents.TOOL)
        if auto_mini:
            tool_mini["description"] = ("Use proactively for complex planning, risky edits, game data, documentation, modularity or independent test design. Prefer one role. "
                                        "Skip trivial requests. " + tool_mini["description"])
        TOOLS.append(tool_mini)

FOND = False
if os.getenv("HUB_RENFORT") == "1" and sys.argv[1:] != ["--worker"]:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import renfort
    FOND = renfort.available()
    if FOND:
        TOOLS.append(dict(renfort.TOOL))


def agent_fond(action, mission=None):
    folder = Path(os.getenv("CLAUDE_PROJECT_DIR") or os.getcwd()).resolve()
    if action == "lancer":
        renfort.submit(folder, mission)
        return "Mission ajoutée. Continue ton travail, puis récupère la réponse avec action=resultats (souvent 5 à 20 minutes)."
    if action != "resultats" or mission is not None:
        raise ValueError("Utilise action=resultats seul, ou action=lancer avec une mission.")
    return renfort.results(folder)


for tool in TOOLS:
    tool["annotations"] = {"readOnlyHint": True, "destructiveHint": False, "openWorldHint": False}


def capture(args, audit=False):
    if audit:
        args = dict(args, audit=True, image=CAPTURE)
    try:
        proc = subprocess.run([sys.executable, "-I", "-B", str(Path(__file__).with_name("capture.py"))],
                              input=json.dumps(args).encode(), capture_output=True, timeout=35,
                              creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    except subprocess.TimeoutExpired:
        raise ValueError("Délai de capture dépassé.")
    if audit and not proc.returncode:
        report = json.loads(proc.stdout)
        content = [{"type":"text", "text":json.dumps(report["metrics"], ensure_ascii=False)}]
        if report["png"]:
            content.append({"type":"image","data":report["png"],"mimeType":"image/png"})
        return content
    if proc.returncode or not proc.stdout.startswith(b"\x89PNG"):
        raise ValueError(proc.stderr.decode("utf-8", "replace")[:200] or "Capture impossible.")
    return {"type": "image", "data": base64.b64encode(proc.stdout).decode("ascii"), "mimeType": "image/png"}


def search(query):
    if not isinstance(query, str) or len(query) > 120:
        raise ValueError("Recherche invalide")
    def words(text):
        return re.findall("[a-z0-9]+", unicodedata.normalize("NFKD", text.lower()).encode("ascii", "ignore").decode())
    keys = [k for k in words(query) if len(k) > 2 and k not in ("hub", "les", "des", "the")]
    return [s for s in CATALOG if any(k in " ".join(words(s)) for k in keys)] or CATALOG


def snapshot(root):
    # Aucun argument du modèle ne sert de chemin, d'adresse ou de requête SQL.
    result = {"models": [], "runs": [], "tests": []}
    models_dir = root / "GodotLocalAI" / "HuggingFace"
    for folder in sorted(models_dir.glob("*"))[:500]:
        meta = folder / "installed.json"
        if not folder.is_dir() or folder.resolve().parent != models_dir.resolve():
            continue
        if not any(not re.search(r"mmproj|^mtp[-_.]|(?:^|[-_.])dflash(?:[-_.]?2)?[-_.]", p.name, re.I)
                   for p in folder.glob("*.gguf")):
            continue
        info = {}
        try:
            if meta.resolve().parent == folder.resolve() and meta.stat().st_size <= 262144:
                info = json.loads(meta.read_text(encoding="utf-8-sig"))
        except (OSError, ValueError):
            pass
        if not isinstance(info, dict):
            info = {}
        result["models"].append(dict(alias=folder.name, name=str(info.get("Name") or folder.name)[:160],
                                     quant=str(info.get("Quant") or "")[:24],
                                     bytes=info.get("Bytes") if type(info.get("Bytes")) is int else None))
    db = root / "LaboLLM" / "labo.db"
    if not db.is_file():
        return result
    with contextlib.closing(sqlite3.connect(db.as_uri() + "?mode=ro", uri=True, timeout=1)) as conn:
        conn.row_factory = sqlite3.Row
        rows = conn.execute("""SELECT id, substr(model_name,1,160) model, status, quant, summary, options
                               FROM runs ORDER BY id DESC LIMIT 200""")
        for r in rows:
            summary = json.loads(r["summary"] or "{}") or {}
            opts = json.loads(r["options"] or "{}") or {}
            suites = {k: v.get("score") for k,v in summary.get("by_suite",{}).items()}
            result["runs"].append(dict(id=r["id"], model=r["model"], status=r["status"], quant=r["quant"],
                                  score=summary.get("score"), passed=summary.get("passed"), tests=summary.get("tests"),
                                  tps=summary.get("tg"), ttft=summary.get("ttft"), ctx=opts.get("ctx"),
                                  threads=opts.get("threads"), ngl=opts.get("ngl"), suites=suites))
        result["tests"] = [dict(r) for r in conn.execute("""SELECT run_id, suite, test_id test, score,
            passed, tg_tps tps, ttft, completion_tokens tokens FROM results ORDER BY id DESC LIMIT 5000""")]
    return result


def worker():
    # Pas de module JS natif, de rappel Python ni de descripteur transmis au contexte JS.
    sys.path.insert(0, str(RUNTIME / "lib"))
    import quickjs
    payload = json.loads(sys.stdin.buffer.read())
    ctx = quickjs.Context()
    ctx.set_memory_limit(48 * 1024 * 1024)
    ctx.set_max_stack_size(512 * 1024)
    ctx.set_time_limit(1)
    ctx.eval(Path(__file__).with_name("api.js").read_text(encoding="utf-8"))
    ctx.set("payloadJSON", json.dumps(payload["values"], ensure_ascii=True, allow_nan=False))
    ctx.eval("const {hub,data}=prepare(JSON.parse(payloadJSON)); payloadJSON=null;")
    # Compiler séparément le corps du programme et sérialiser dans la limite de temps.
    value = ctx.eval('JSON.stringify((function(){"use strict";\n' + payload["code"] + '\n})())')
    if not isinstance(value, str):
        raise ValueError("Utilise return pour renvoyer une valeur JSON.")
    if len(value.encode("utf-8")) > MAX_RESULT:
        raise ValueError("Résultat trop long. Filtre ou résume les données avant return.")
    sys.stdout.buffer.write(value.encode("utf-8"))


def execute(code, data=None):
    if not isinstance(code, str) or not code.strip() or len(code) > 12000:
        raise ValueError("Code JavaScript vide ou trop long.")
    if len(json.dumps(data, ensure_ascii=True, allow_nan=False)) > 65536:
        raise ValueError("Données trop longues.")
    values = snapshot(DATA)
    values["data"] = data
    raw = json.dumps({"values":values, "code":code}, ensure_ascii=True, allow_nan=False).encode()
    if len(raw) > 4 * 1024 * 1024:
        raise ValueError("Données du Labo trop volumineuses.")
    env = {k: os.environ[k] for k in ("SystemRoot","WINDIR") if k in os.environ}
    try:
        proc = subprocess.run([sys.executable, "-I", "-S", "-B", str(Path(__file__).resolve()), "--worker"],
                              input=raw, stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=RUNTIME,
                              env=env, timeout=4, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    except subprocess.TimeoutExpired:
        raise ValueError("Délai JavaScript dépassé.") from None
    if proc.returncode:
        raise ValueError(proc.stderr.decode("utf-8","replace")[:320] or "Exécution interrompue.")
    return json.loads(proc.stdout)


def handle(req):
    if not isinstance(req, dict) or req.get("jsonrpc") != "2.0":
        return {"jsonrpc":"2.0","id":None,"error":{"code":-32600,"message":"Requête invalide"}}
    if "id" not in req:
        return None
    resp = {"jsonrpc":"2.0","id":req["id"]}
    method, params = req.get("method"), req.get("params") or {}
    if not isinstance(params, dict):
        return dict(resp, error={"code":-32602, "message":"Paramètres invalides"})
    if method == "initialize":
        version = params.get("protocolVersion")
        if version not in ("2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"):
            version = "2025-06-18"
        return dict(resp, result={"protocolVersion":version, "capabilities":{"tools":{}},
                    "serverInfo":{"name":"codemode","version":VERSION}})
    if method == "ping":
        return dict(resp, result={})
    if method == "tools/list":
        return dict(resp, result={"tools":TOOLS})
    if method != "tools/call":
        return dict(resp, error={"code":-32601,"message":"Méthode inconnue"})
    name, args = params.get("name"), params.get("arguments", {})
    try:
        if isinstance(args,dict) and name == "search" and set(args) <= {"query"}:
            value = search(args.get("query",""))
        elif isinstance(args,dict) and name == "execute" and set(args) <= {"code","data"}:
            value = execute(args.get("code"),args.get("data"))
        elif MINI and name == "mini_agents" and isinstance(args, dict) and set(args) == {"mission", "roles"}:
            value = mini_agents.consult(**args)
        elif FOND and name == "agent_fond" and isinstance(args, dict) and "action" in args and set(args) <= {"action", "mission"}:
            return dict(resp, result={"content":[{"type":"text", "text":agent_fond(**args)}], "isError":False})
        elif AUDIT and name == "audit" and isinstance(args, dict) and "url" in args and set(args) <= {"url","width","height"}:
            return dict(resp, result={"content":capture(args, True), "isError":False})
        elif CAPTURE and name == "capture" and isinstance(args, dict) and "url" in args and set(args) <= {"url","width","height"}:
            return dict(resp, result={"content":[capture(args)], "isError":False})
        else:
            raise ValueError("Outil ou arguments inconnus.")
        text = json.dumps(value, ensure_ascii=False, separators=(",",":"), allow_nan=False)
        error = False
    except (ValueError, RecursionError) as exc:
        text, error = str(exc)[:320], True
    except Exception:
        text, error = "Code Mode indisponible. Vérifie le moteur et les données du Labo.", True
    return dict(resp, result={"content":[{"type":"text", "text":text}], "isError":error})


def serve():
    while True:
        line = sys.stdin.buffer.readline(MAX_LINE + 1)
        if not line:
            return
        try:
            if len(line) > MAX_LINE:
                while line and not line.endswith(b"\n"):
                    line = sys.stdin.buffer.readline(MAX_LINE + 1)
                raise ValueError()
            reply = handle(json.loads(line))
        except (ValueError, RecursionError):
            reply = {"jsonrpc":"2.0","id":None,"error":{"code":-32700,"message":"JSON invalide"}}
        if reply is not None:
            sys.stdout.buffer.write(json.dumps(reply, ensure_ascii=True).encode()+b"\n")
            sys.stdout.flush()


if __name__ == "__main__":
    if sys.argv[1:] == ["--worker"]:
        try:
            worker()
        except BaseException as exc:
            sys.stderr.buffer.write((str(exc).splitlines() or ["Erreur JavaScript"])[0][:300].encode("utf-8","replace"))
            sys.exit(1)
    else:
        if MINI:
            session = mini_agents.Signal("session", "qwen")
            session.update("auto" if auto_mini else "manual")
        try:
            serve()
        finally:
            if MINI:
                session.close()
