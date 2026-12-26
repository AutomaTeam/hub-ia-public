"""File d'attente des tests : un modele apres l'autre, chaque suite, chaque test, correction et statistiques."""
import json
import statistics
import subprocess
import threading
import time
import traceback
from pathlib import Path

from . import capabilities, config, db, engine as eng, evaluators, generateurs, gguf, practical, suites as S, sysinfo

NO_WINDOW = 0x08000000
DEFAULT_OPTIONS = {"ctx": None, "ngl": "auto", "n_cpu_moe": None, "kv_type": "f16", "flash": "on", "threads": None,
                   "reasoning": "off", "think_tokens": 4096, "temperature": 0.0, "repeats": 1, "bench": True,
                   "bench_depth": 0, "bench_reps": 3, "stop_hub": False, "timeout": 300, "keep_loaded": False,
                   "extra_args": "", "mmproj": False, "max_tokens_scale": 1.0, "seed": 42, "nuit": False}
BILAN_NUIT = config.DATA_DIR / "nuit-bilan.json"


def nuit_ouverte():
    s = config.load_settings()
    d, f, h = int(s.get("nuit_debut", 1)), int(s.get("nuit_fin", 7)), time.localtime().tm_hour
    return d <= h < f if d < f else (h >= d or h < f)


def hub_stop(log):
    """Arrete le serveur Qwen du hub par son propre script (meme logique que le bouton Arreter du hub)."""
    if not config.HUB_SCRIPT.exists():
        raise RuntimeError("script du hub introuvable")
    log("Arrêt du serveur Qwen du hub pour libérer le GPU …")
    try:   # le hub lit ce fichier : arret voulu, pas d'alerte "arrete sans passer par le hub"
        (config.DATA_DIR / "arret-hub.txt").write_text(str(time.time()), encoding="utf-8")
    except OSError:
        pass
    r = subprocess.run(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(config.HUB_SCRIPT),
                        "-Action", "Stop"], capture_output=True, text=True, timeout=90, creationflags=NO_WINDOW,
                       stdin=subprocess.DEVNULL, encoding="utf-8", errors="replace")
    out = (r.stdout + r.stderr).strip()
    time.sleep(2)
    log("Hub : " + (out.splitlines()[-1] if out else "commande envoyée"))
    return out


def resolve_model(spec):
    kind = spec.get("kind", "local")
    if kind == "local":
        m = gguf.find(spec["key"])
        if not m:
            raise ValueError("modèle local introuvable : " + spec["key"])
        caps = capabilities.describe(m, capabilities.read())
        return {"kind": "local", "key": m["key"], "name": m["name"], "path": m["path"], "quant": m.get("quant"),
                "bytes": m.get("bytes"), "params_b": m.get("params_b"), "mmproj": m["mmproj"] if caps["vision"] else None,
                "ctx_train": m.get("ctx_train"), "active_b": m.get("active_b")}
    if kind == "hub":
        h = sysinfo.hub_server()
        if not h.get("running"):
            raise ValueError("le serveur Qwen du hub ne tourne pas")
        mp = h.get("model_path") or ""
        loc = next((m for m in gguf.scan() if mp and (Path(m["path"]).name.lower() == Path(mp).name.lower()
                                                      or any(Path(x).name.lower() == Path(mp).name.lower() for x in m.get("parts", [])))), None)
        name = "Hub : " + (loc["name"] if loc else Path(mp).stem or "Qwen")
        return {"kind": "endpoint", "key": "hub:" + Path(mp).name.lower(), "name": name,
                "url": h["url"], "model": (h.get("models") or ["claude-sonnet-4-5"])[0], "api_key": "",
                "quant": (loc or {}).get("quant") or gguf.quant_from_name(mp), "ctx_train": h.get("n_ctx"),
                "bytes": (loc or {}).get("bytes"), "params_b": (loc or {}).get("params_b")}
    url = spec["url"].rstrip("/")
    return {"kind": "endpoint", "key": f"api:{url}|{spec.get('model', '')}", "name": spec.get("name") or spec.get("model")
            or url, "url": url, "model": spec.get("model", ""), "api_key": spec.get("api_key", ""), "quant": None}


class Runner:
    def __init__(self, engine, monitor, log):
        self.engine, self.monitor, self.log = engine, monitor, log
        self.paused = None          # fonction : True tant que le moteur est pris (reglage du serveur Qwen)
        self.queue = []
        self.cancelled = set()
        self.current = None
        self.specs = {}
        self.nuits = set()          # executions a faire la nuit (attendent la plage horaire)
        self.nuit_faites = []       # executions de nuit terminees, pour le bilan du matin
        self.nuit_hub = False       # le serveur Qwen du hub a ete arrete pour elles
        self._wake = threading.Event()
        self._lock = threading.Lock()
        threading.Thread(target=self._worker, daemon=True, name="runner").start()

    # -- API -----------------------------------------------------------------------------------------------------
    def submit(self, models, suite_ids, options, tag=""):
        opts = dict(DEFAULT_OPTIONS)
        opts.update({k: v for k, v in (options or {}).items() if v is not None})
        known = {s["id"] for s in S.all_suites()}
        suite_ids = [s for s in suite_ids if s in known]
        if not suite_ids:
            raise ValueError("aucune suite de tests choisie")
        if not models:
            raise ValueError("aucun modèle choisi")
        for sid in set(suite_ids).intersection(practical.LANGUAGES):
            practical.LANGUAGES[sid].check()
        # Valider tous les modèles avant la première écriture. Le worker voit la campagne en une fois.
        resolved = [resolve_model(spec) for spec in models]
        with self._lock:
            ids = db.create_runs(resolved, suite_ids, opts, tag)
            self.specs.update(zip(ids, resolved))
            self.queue.extend(ids)
            if opts.get("nuit"):
                self.nuits.update(ids)
        self.log(f"{len(ids)} exécution(s) ajoutée(s) à la file{' pour la nuit' if opts.get('nuit') else ''} : " + ", ".join(S.get(s)["name"] for s in suite_ids))
        self._wake.set()
        return ids

    def _remove_waiting(self, run_id):
        db.update_run(run_id, status="annulé", finished=time.time())
        self.queue.remove(run_id)
        self.nuits.discard(run_id)
        self.specs.pop(run_id, None)

    def cancel(self, run_id):
        with self._lock:
            if run_id in self.queue:
                self._remove_waiting(run_id)
            elif self.current and self.current["run_id"] == run_id:
                self.cancelled.add(run_id)

    def cancel_all(self):
        with self._lock:
            for rid in list(self.queue):
                self._remove_waiting(rid)
            if self.current:
                self.cancelled.add(self.current["run_id"])

    def delete(self, run_id):
        with self._lock:
            if run_id in self.queue or (self.current and self.current["run_id"] == run_id):
                raise ValueError("Annulez d’abord ce test dans la file et attendez son arrêt.")
            db.delete_run(run_id)

    def state(self):
        with self._lock:
            return {"current": dict(self.current) if self.current else None, "queue": list(self.queue),
                    "nuits": [r for r in self.queue if r in self.nuits],
                    "models": {rid: self.specs[rid]["name"] for rid in self.queue}}

    def busy(self):
        return bool(self.current or self.queue)

    def nuit_attente(self):
        with self._lock:
            return len([r for r in self.queue if r in self.nuits])

    def _suivante(self):
        """Prochaine execution : celles « de nuit » attendent la plage horaire et un serveur Qwen inoccupe."""
        ouverte = None
        with self._lock:
            waiting = [(rid, rid in self.nuits) for rid in self.queue]
        for rid, night in waiting:
            if not night:
                return rid
            if ouverte is None:
                ouverte = nuit_ouverte() and not sysinfo.hub_busy()
            if ouverte:
                return rid
        return None

    def _bilan_nuit(self):
        """Fin de la nuit (plus rien a faire, ou plage horaire finie) : bilan ecrit pour le hub (notification au reveil)."""
        if not self.nuit_faites or self.current:
            return
        with self._lock:
            reste = [r for r in self.queue if r in self.nuits]
        if reste and nuit_ouverte():
            return
        runs = []
        for rid in self.nuit_faites:
            try:
                r = db.get_run(rid)
                sm = r.get("summary") or {}
                runs.append({"id": rid, "model": r["model_name"], "status": r["status"], "score": sm.get("score"), "tg": sm.get("tg") or sm.get("bench_tg")})
            except Exception:
                pass
        BILAN_NUIT.write_text(json.dumps({"fini": time.time(), "vu": False, "hub_arrete": self.nuit_hub, "reste": len(reste), "runs": runs},
                                         ensure_ascii=False), encoding="utf-8")
        self.log(f"Tests de nuit : {len(runs)} exécution(s) terminée(s), bilan prêt pour le hub")
        self.nuit_faites, self.nuit_hub = [], False

    # -- travail ---------------------------------------------------------------------------------------------------
    def _worker(self):
        while True:
            self._wake.wait(3)
            self._wake.clear()
            # tests de nuit en attente : le PC ne se met pas en veille (meme fil a chaque fois, comme le veut Windows)
            try:
                import ctypes
                ctypes.windll.kernel32.SetThreadExecutionState(0x80000001 if (self.nuits or (self.current and self.current["run_id"] in self.nuits)) else 0x80000000)
            except Exception:
                pass
            try:
                self._bilan_nuit()
            except Exception as e:
                self.log(f"Bilan de nuit impossible : {e}")
            while True:
                if self.paused and self.paused():
                    break           # reglage du serveur en cours sur le moteur : les tests attendent
                rid = self._suivante()
                with self._lock:
                    if rid is None or rid not in self.queue:
                        break
                    self.queue.remove(rid)
                    self.current = {"run_id": rid, "model": self.specs[rid]["name"], "phase": "préparation",
                                    "done": 0, "total": 0, "started": time.time()}
                try:
                    self._process(rid)
                except Exception as e:
                    st = "annulé" if rid in self.cancelled else "erreur"
                    try:
                        run = db.get_run(rid)
                        partial = self._summarize(rid, run["suites"])
                        partial["partial"] = True
                    except Exception:
                        partial = {}
                    db.update_run(rid, status=st, error=None if st == "annulé" else str(e)[:4000],
                                  finished=time.time(), summary=partial)
                    self.log(f"■ Exécution #{rid} annulée" if st == "annulé" else f"✖ Exécution #{rid} en erreur : {e}")
                    if st == "erreur":
                        self.log(traceback.format_exc(limit=3).strip().splitlines()[-1])
                    try:
                        self.engine.stop()
                    except Exception:
                        pass
                finally:
                    self.monitor.run_id = None
                    with self._lock:
                        self.current = None
                        self.specs.pop(rid, None)
                        self.cancelled.discard(rid)
                        if rid in self.nuits:
                            self.nuits.discard(rid)
                            self.nuit_faites.append(rid)

    def _set(self, **kw):
        if self.current is not None:
            self.current.update(kw)

    def _process(self, rid):
        run = db.get_run(rid)
        opts = run["options"]
        m = self.specs.get(rid) or resolve_model({"kind": run["model_kind"] or "local", "key": run["model_key"]})
        cancel = lambda: rid in self.cancelled
        t_start = time.time()
        self.current = {"run_id": rid, "model": m["name"], "phase": "préparation", "suite": None, "test": None,
                        "done": 0, "total": 0, "started": t_start, "last_output": "", "last_score": None}
        db.update_run(rid, status="en cours", started=t_start)
        self.monitor.run_id = rid
        self.log(f"▶ Exécution #{rid} : {m['name']}")
        summary = {"vram_before": self.monitor.last().get("vram_used"), "warnings": []}
        suite_ids = run["suites"]
        local = m["kind"] == "local"

        if local:
            hub = sysinfo.hub_server()
            if hub.get("running"):
                if opts.get("stop_hub") or opts.get("nuit"):
                    hub_stop(self.log)
                    if opts.get("nuit"):
                        self.nuit_hub = True
                    summary["vram_before"] = sysinfo.gpu().get("vram_used")
                else:
                    w = ("Le serveur Qwen du hub occupe la carte graphique pendant ce test : le modèle testé a "
                         "moins de VRAM, les vitesses sont plus basses que la normale.")
                    summary["warnings"].append(w)
                    self.log("⚠ " + w)
            if not eng.port_free(self.engine.port) and not self.engine.running():
                raise RuntimeError(f"le port de test {self.engine.port} est occupé")

        # 1) banc llama-bench (avant le serveur : il charge le modele lui-meme)
        if "vitesse" in suite_ids and local and opts.get("bench", True):
            self._set(phase="llama-bench (vitesse brute)")
            self.engine.stop()
            self.log("llama-bench en cours …")
            try:
                rows = eng.llama_bench(m, opts, cancel)
                summary["bench"] = rows
                for r in rows:
                    label = f"llama-bench {r['kind']}{r['n']}" + (f" à {r['depth']} jetons" if r["depth"] else "")
                    db.add_result(rid, {"suite": "vitesse", "test_id": f"bench_{r['kind']}{r['n']}_d{r['depth']}",
                                        "title": label, "score": None, "passed": True,
                                        "detail": f"{r['tps']:.1f} jetons/s (± {r['stddev'] or 0:.1f})",
                                        "pp_tps": r["tps"] if r["kind"] == "pp" else None,
                                        "tg_tps": r["tps"] if r["kind"] == "tg" else None})
                pp = [r["tps"] for r in rows if r["kind"] == "pp" and not r["depth"]]
                tg = [r["tps"] for r in rows if r["kind"] == "tg" and not r["depth"]]
                summary["bench_pp"] = pp[0] if pp else None
                summary["bench_tg"] = tg[0] if tg else None
                self.log(f"llama-bench : lecture {summary['bench_pp'] or 0:.0f} j/s, écriture {summary['bench_tg'] or 0:.1f} j/s")
            except Exception as e:
                if cancel():
                    raise
                summary["warnings"].append(f"llama-bench a échoué : {e}")
                self.log(f"⚠ llama-bench : {e}")

        # 2) serveur
        if local:
            self._set(phase="chargement du modèle")
            if opts.get("ctx") in (None, "", 0):
                opts["ctx"] = min(int(config.load_settings()["default_ctx"]), int(m.get("ctx_train") or 10**9))
            t_load = self.engine.start(m, opts, cancel)
            summary["load_time"] = t_load
            summary["engine"] = self.engine.info
            summary["args"] = " ".join(self.engine.args[1:])
            summary["log"] = str(self.engine.log_path)
            base, api_model, key = self.engine.base + "/v1", "labo-test", ""
            ctx = self.engine.info.get("n_ctx") or int(opts["ctx"])
            time.sleep(1.5)
            summary["vram_loaded"] = sysinfo.gpu().get("vram_used")
        else:
            base, api_model, key = m["url"], m["model"], m.get("api_key", "")
            ctx = int(opts.get("ctx") or m.get("ctx_train") or 16384)
        summary["ctx"] = ctx

        # 3) plan des tests
        plan = []
        for sid in suite_ids:
            suite = S.get(sid)
            if sid == "vitesse":
                plan += [(suite, t) for t in self._speed_tests(ctx, local)]
            elif sid == "contexte_long":
                plan += [(suite, t) for t in S.long_context_tests(ctx)]
            elif sid in generateurs.GENERATEURS:
                plan += [(suite, t) for t in generateurs.generer(sid, int(opts.get("seed") or 42))]
            else:
                plan += [(suite, t) for t in suite.get("tests", [])]
        reps = max(1, int(opts.get("repeats") or 1))
        self._set(total=len(plan) * reps, phase="tests")
        durations = []
        programs = {}

        done = 0
        for suite, test in plan:
            for rep in range(reps):
                if cancel():
                    raise RuntimeError("annulé")
                self._set(suite=suite["name"], test=test.get("title"), done=done)
                t0 = time.time()
                res = self._one(rid, suite, test, opts, base, api_model, key, local, cancel, rep)
                if suite["id"] in practical.LANGUAGES:
                    programs.setdefault(suite["id"], []).append(res)
                durations.append(time.time() - t0)
                done += 1
                avg = sum(durations[-10:]) / len(durations[-10:])
                self._set(done=done, eta=avg * (len(plan) * reps - done), last_output=(res.get("output") or "")[:400],
                          last_score=res.get("score"), last_title=test.get("title"), last_tg=res.get("tg_tps"))
                if local and not self.engine.running():
                    raise RuntimeError("le serveur llama s'est arrêté pendant les tests :\n" + self.engine.log_tail(15))

        # 4) statistiques
        summary.update(self._summarize(rid, suite_ids))
        for sid, rows in programs.items():
            summary["by_suite"][sid].update(practical.programs.totals(rows))
        summary["vram_peak"] = self.monitor.peak_vram(t_start)
        summary["duration"] = time.time() - t_start
        db.update_run(rid, status="terminé", finished=time.time(), summary=summary, options=opts)
        g = summary.get("score")
        self.log(f"✔ Exécution #{rid} terminée : {m['name']} — score {g:.1f}/100" if g is not None
                 else f"✔ Exécution #{rid} terminée : {m['name']}")
        if local and not (opts.get("keep_loaded") and not self.queue):
            self.engine.stop()

    def _speed_tests(self, ctx, local):
        tests = [{"id": "ttft", "title": "Premier jeton (question courte)", "speed": "ttft",
                  "prompt": "Dis simplement bonjour.", "max_tokens": 16},
                 {"id": "tg512", "title": "Écriture longue (512 jetons)", "speed": "tg",
                  "prompt": S.SPEED_PROMPT_LONG, "max_tokens": 512, "ignore_eos": local}]
        n = min(8000, int(ctx * 0.6))
        if n >= 1500:
            tests.append({"id": f"pp{n // 1000}k", "title": f"Lecture d'un texte de ~{n // 1000}k jetons", "speed": "pp",
                          "prompt": S.filler(int(n * S.CHARS_PER_TOKEN), 7) + "\n\nRésume ce texte en une phrase.", "max_tokens": 48})
        return tests

    def _one(self, rid, suite, test, opts, base, api_model, key, local, cancel, rep):
        msgs = []
        sys_prompt = test.get("system") or suite.get("system")
        if sys_prompt:
            msgs.append({"role": "system", "content": sys_prompt})
        msgs.append({"role": "user", "content": test["prompt"]})
        max_tokens = int((test.get("max_tokens") or suite.get("max_tokens") or 512) * float(opts.get("max_tokens_scale") or 1))
        reasoning = opts.get("reasoning", "off")
        payload = {"model": api_model, "messages": msgs, "temperature": float(opts.get("temperature") or 0)}
        llama_like = local or "127.0.0.1" in base or "localhost" in base
        if reasoning == "off":
            if llama_like:
                payload["chat_template_kwargs"] = {"enable_thinking": False}
        elif not test.get("speed"):
            max_tokens += int(opts.get("think_tokens") or 4096)
        payload["max_tokens"] = max_tokens
        if llama_like:
            payload["seed"] = int(opts.get("seed") or 42) + rep
            payload["cache_prompt"] = test.get("speed") != "pp"
            if test.get("ignore_eos"):
                payload["ignore_eos"] = True
        if suite.get("tools"):
            payload["tools"] = suite["tools"]
        r = {"suite": suite["id"], "test_id": test["id"] + (f"#{rep + 1}" if rep else ""), "title": test.get("title"),
             "prompt": test["prompt"] if len(test["prompt"]) < 4000 else test["prompt"][:1500] + " […] " + test["prompt"][-800:]}
        if suite.get("builtin") and suite["id"] in practical.SUITES:
            try:
                practical.run(r, test, base, payload, key, int(opts.get("timeout") or 300), cancel)
            except Exception as exc:
                if cancel():
                    raise
                r.update(score=None, passed=False, detail=f"Non évalué · {exc}")
                self.log(f"Épreuve {r['test_id']} non évaluée · {exc}")
            db.add_result(rid, r)
            return r
        try:
            out = eng.chat(base, payload, key, timeout=int(opts.get("timeout") or 300), cancel=cancel)
        except Exception as e:
            if cancel():
                raise
            r.update(score=0.0 if not test.get("speed") else None, passed=False, detail=f"erreur : {e}", output="")
            db.add_result(rid, r)
            return r
        r.update(output=out["text"] + ("\n[appels d'outils] " + str(out["tool_calls"]) if out["tool_calls"] else ""),
                 reasoning=out["reasoning"][:20000], ttft=out["ttft"], duration=out["duration"],
                 prompt_tokens=out["prompt_tokens"], completion_tokens=out["completion_tokens"],
                 pp_tps=out["pp_tps"], tg_tps=out["tg_tps"])
        if test.get("speed"):
            parts = []
            if out["ttft"] is not None:
                parts.append(f"premier jeton {out['ttft'] * 1000:.0f} ms")
            if out["pp_tps"]:
                parts.append(f"lecture {out['pp_tps']:.0f} j/s ({out['prompt_tokens']} jetons)")
            if out["tg_tps"]:
                parts.append(f"écriture {out['tg_tps']:.1f} j/s ({out['completion_tokens']} jetons)")
            r.update(score=None, passed=True, detail=", ".join(parts))
        else:
            score, detail = evaluators.evaluate(test["eval"], out["text"], tool_calls=out["tool_calls"],
                                                prompt=test["prompt"])
            if out["finish"] == "length" and (score or 0) < 1:
                detail += "\n(réponse coupée : limite de jetons atteinte" + (
                    ", le raisonnement a peut-être tout consommé)" if out["reasoning"] else ")")
            r.update(score=score, passed=score is not None and score >= 0.999, detail=detail,
                     expected=str(test["eval"].get("value", test["eval"].get("name", "")))[:500])
        db.add_result(rid, r)
        return r

    def _summarize(self, rid, suite_ids):
        rows = db.q("SELECT * FROM results WHERE run_id=?", (rid,))
        by = {}
        for sid in suite_ids:
            rs = [r for r in rows if r["suite"] == sid]
            scored = [r["score"] for r in rs if r["score"] is not None]
            incomplete = sid in practical.SUITES and len(scored) != len(rs)
            tg = [r["tg_tps"] for r in rs if r["tg_tps"] and not r["test_id"].startswith("bench")]
            tt = [r["ttft"] for r in rs if r["ttft"]]
            # marge d'erreur a 95 % (points) : un ecart entre deux modeles plus petit que leurs marges n'est pas significatif
            marge = round(196 * statistics.pstdev(scored) / len(scored) ** 0.5, 1) if len(scored) >= 2 else None
            by[sid] = {"score": round(100 * sum(scored) / len(scored), 1) if scored and not incomplete else None, "n": len(rs),
                       "marge": marge,
                       "scored": len(scored), "passed": sum(1 for r in rs if r["passed"] and r["score"] is not None),
                       "tg": round(statistics.median(tg), 1) if tg else None,
                       "ttft": round(statistics.median(tt), 3) if tt else None}
        scores = [v["score"] for k, v in by.items() if v["score"] is not None]
        api = [r for r in rows if not (r["test_id"] or "").startswith("bench")]
        tg = [r["tg_tps"] for r in api if r["tg_tps"] and (r["completion_tokens"] or 0) >= 16]
        pp = [r["pp_tps"] for r in api if r["pp_tps"] and (r["prompt_tokens"] or 0) >= 256]
        tt = [r["ttft"] for r in api if r["ttft"] and r["suite"] != "contexte_long"]
        sp = {r["test_id"]: r for r in rows if r["suite"] == "vitesse"}
        valid = not any(k in practical.SUITES and v["score"] is None for k, v in by.items())
        marges = [v["marge"] for v in by.values() if v["score"] is not None and v.get("marge") is not None]
        return {"by_suite": by, "score": round(sum(scores) / len(scores), 1) if scores and valid else None,
                "marge": round(sum(m * m for m in marges) ** 0.5 / len(marges), 1) if marges and len(marges) == len(scores) else None,
                "tests": len([r for r in rows if r["score"] is not None]),
                "passed": sum(1 for r in rows if r["passed"] and r["score"] is not None),
                "tg": round(statistics.median(tg), 1) if tg else None,
                "pp": round(max(pp), 1) if pp else None,
                "ttft": round(statistics.median(tt), 3) if tt else None,
                "tg_long": (sp.get("tg512") or {}).get("tg_tps"),
                "tokens_out": sum(r["completion_tokens"] or 0 for r in api),
                "tokens_in": sum(r["prompt_tokens"] or 0 for r in api)}
