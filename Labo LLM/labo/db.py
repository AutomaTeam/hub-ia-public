"""Base SQLite : executions de tests, resultats detailles, mesures materielles."""
import json
import sqlite3
import threading
import time

from .config import DATA_DIR

DB_PATH = DATA_DIR / "labo.db"
_lock = threading.RLock()
_conn = sqlite3.connect(DB_PATH, check_same_thread=False)
_conn.row_factory = sqlite3.Row
_conn.execute("PRAGMA journal_mode=WAL")

_conn.executescript("""
CREATE TABLE IF NOT EXISTS runs(
  id INTEGER PRIMARY KEY, created REAL, started REAL, finished REAL, status TEXT,
  model_key TEXT, model_name TEXT, model_kind TEXT, quant TEXT, size_bytes INTEGER, params_b REAL,
  suites TEXT, options TEXT, summary TEXT, error TEXT, tag TEXT);
CREATE TABLE IF NOT EXISTS results(
  id INTEGER PRIMARY KEY, run_id INTEGER, suite TEXT, test_id TEXT, title TEXT, score REAL, passed INTEGER,
  prompt TEXT, output TEXT, reasoning TEXT, expected TEXT, detail TEXT,
  ttft REAL, duration REAL, prompt_tokens INTEGER, completion_tokens INTEGER, pp_tps REAL, tg_tps REAL);
CREATE TABLE IF NOT EXISTS metrics(
  run_id INTEGER, t REAL, vram_used REAL, vram_total REAL, gpu_util REAL, gpu_temp REAL, gpu_power REAL,
  ram_used REAL, cpu REAL);
CREATE INDEX IF NOT EXISTS ix_results_run ON results(run_id);
CREATE INDEX IF NOT EXISTS ix_metrics_run ON metrics(run_id);
""")
_conn.commit()


def _rows(cur):
    return [dict(r) for r in cur.fetchall()]


def q(sql, args=()):
    with _lock:
        return _rows(_conn.execute(sql, args))


def x(sql, args=()):
    with _lock:
        cur = _conn.execute(sql, args)
        _conn.commit()
        return cur.lastrowid


def create_runs(models, suites, options, tag=""):
    """Une campagne complète ou aucune ligne si une insertion échoue."""
    args = json.dumps(suites), json.dumps(options), tag
    query = ("INSERT INTO runs(created,status,model_key,model_name,model_kind,quant,size_bytes,params_b,suites,options,tag)"
             " VALUES(?,?,?,?,?,?,?,?,?,?,?)")
    with _lock, _conn:
        return [_conn.execute(query, (
            time.time(), "en attente", model.get("key"), model.get("name"), model.get("kind"), model.get("quant"),
            model.get("bytes"), model.get("params_b"), *args)).lastrowid for model in models]


def create_run(model, suites, options, tag=""):
    return create_runs([model], suites, options, tag)[0]


def update_run(run_id, **fields):
    if not fields:
        return
    for k in ("summary", "options", "suites"):
        if k in fields and not isinstance(fields[k], str):
            fields[k] = json.dumps(fields[k], ensure_ascii=False)
    cols = ",".join(f"{k}=?" for k in fields)
    x(f"UPDATE runs SET {cols} WHERE id=?", (*fields.values(), run_id))


def add_result(run_id, r):
    x("INSERT INTO results(run_id,suite,test_id,title,score,passed,prompt,output,reasoning,expected,detail,ttft,duration,"
      "prompt_tokens,completion_tokens,pp_tps,tg_tps) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
      (run_id, r.get("suite"), r.get("test_id"), r.get("title"), r.get("score"), 1 if r.get("passed") else 0,
       r.get("prompt"), r.get("output"), r.get("reasoning"), r.get("expected"), r.get("detail"), r.get("ttft"),
       r.get("duration"), r.get("prompt_tokens"), r.get("completion_tokens"), r.get("pp_tps"), r.get("tg_tps")))


def add_metric(run_id, s):
    x("INSERT INTO metrics VALUES(?,?,?,?,?,?,?,?,?)",
      (run_id, s["t"], s.get("vram_used"), s.get("vram_total"), s.get("gpu_util"), s.get("gpu_temp"),
       s.get("gpu_power"), s.get("ram_used"), s.get("cpu")))


def decode_run(r):
    for k in ("summary", "options", "suites"):
        try:
            r[k] = json.loads(r[k]) if r.get(k) else ({} if k != "suites" else [])
        except Exception:
            pass
    return r


def list_runs():
    return [decode_run(r) for r in q("SELECT * FROM runs ORDER BY id DESC")]


def result_view(run_id, view):
    """Les vues légères ne chargent ni mesures par seconde ni contexte inutile."""
    if not q("SELECT id FROM runs WHERE id=?", (run_id,)):
        raise ValueError("exécution introuvable")
    if view == "progress":
        fields = "suite,test_id,title,score,detail,tg_tps,ttft"
    elif view == "review":
        fields = """suite,test_id,title,score,detail,
            CASE WHEN score=0 AND suite IN ('expert_raisonnement','expert_connaissances','expert_contexte')
                 THEN output END AS output, expected, prompt_tokens, completion_tokens, tg_tps, ttft, duration,
            CASE WHEN score=0 AND suite IN ('expert_raisonnement','expert_connaissances','expert_contexte')
                 THEN prompt END AS prompt"""
    elif view == "compare":
        fields = "*"
    else:
        raise ValueError("vue inconnue")
    return {"results": q(f"SELECT {fields} FROM results WHERE run_id=? ORDER BY id", (run_id,))}


def get_run(run_id):
    rows = q("SELECT * FROM runs WHERE id=?", (run_id,))
    if not rows:
        return None
    run = decode_run(rows[0])
    run["results"] = q("SELECT * FROM results WHERE run_id=? ORDER BY id", (run_id,))
    run["metrics"] = q("SELECT * FROM metrics WHERE run_id=? ORDER BY t", (run_id,))
    return run


def delete_run(run_id):
    with _lock:
        for t in ("results", "metrics"):
            _conn.execute(f"DELETE FROM {t} WHERE run_id=?", (run_id,))
        _conn.execute("DELETE FROM runs WHERE id=?", (run_id,))
        _conn.commit()


def mark_interrupted():
    """Au demarrage : les executions restees 'en cours' d'une session precedente sont interrompues."""
    x("UPDATE runs SET status='interrompu', error='Labo LLM ferme pendant le test' "
      "WHERE status NOT IN ('terminé','erreur','annulé','interrompu')")
