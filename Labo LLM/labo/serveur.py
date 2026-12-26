"""Lien avec le serveur Qwen du hub (qwen-claude.ps1, port 8080) :
- quel modele il utilise (lanceur.json du hub) et "Utiliser pour Claude Code" ;
- reglage automatique d'un modele pour ce serveur ("Regler pour le serveur") : essais de repartition carte graphique /
  processeur au contexte du serveur, mesure des vitesses, meilleur choix ecrit dans profils-serveur.json, que
  qwen-claude.ps1 lit au demarrage du serveur.
"""
import json
import threading
import time
from pathlib import Path

from . import config, gguf, suites as S, sysinfo
from . import engine as eng

PREFS_DIR = Path.home() / ".claude-qwen"
PREFS_FILE = PREFS_DIR / "lanceur.json"                       # reglages du hub et du menu (modele, contexte...)
REQUEST_FILE = PREFS_DIR / "lanceur-graphique.modele.txt"     # le hub ouvert applique ce choix tout de suite
PROFILES_FILE = config.DATA_DIR / "profils-serveur.json"

# les deux Qwen4 regles a la main dans qwen-claude.ps1 (cache d'experts, MTP...) : pas de profil automatique
BUILTIN = {"qwen4-35b-a3b-ud-q4_k_m": "q4", "qwen4-35b-a3b-uncensored-q4_k_m": "uncensored"}
# memes profils de contexte que qwen-claude.ps1 ($ProfilsContexte) : type du cache d'attention et taille des lots
CTX_PROFILES = {131072: ("q8_0", 1024), 262144: ("q8_0", 1024), 524288: ("q4_0", 512)}
CONTEXTS = [131072, 262144, 524288]


def server_key(model_path):
    """Cle du modele pour qwen-claude.ps1, ou None s'il n'est pas dans un dossier de HuggingFace."""
    p = Path(model_path)
    if p.parent.parent.resolve() != config.MODELS_DIR.resolve():
        return None
    folder = p.parent.name.lower()
    return BUILTIN.get(folder) or "hf-" + folder


def read_prefs():
    try:
        return json.loads(PREFS_FILE.read_text(encoding="utf-8-sig"))
    except Exception:
        return {}


def read_profiles():
    try:
        return json.loads(PROFILES_FILE.read_text(encoding="utf-8"))
    except Exception:
        return {}


def server_info():
    p = read_prefs()
    return {"model": p.get("modele") or "uncensored", "ctx": int(p.get("contexte") or 131072), "profiles": read_profiles()}


def use_for_server(model_path, log):
    """Choisit ce modele pour le serveur Qwen (prochain demarrage). Le hub ouvert l'applique aussitot."""
    key = server_key(model_path)
    if not key:
        raise ValueError("ce modèle n'est pas dans le dossier des modèles du hub (HuggingFace) : le serveur Qwen ne le voit pas")
    PREFS_DIR.mkdir(parents=True, exist_ok=True)
    p = read_prefs()
    p["modele"] = key
    config.ecrire_atomique(PREFS_FILE, json.dumps(p, ensure_ascii=False, indent=2))
    REQUEST_FILE.write_text(key, encoding="utf-8")
    log(f"Modèle du serveur Qwen (Claude Code) : {key}")
    return key


def _save_profile(folder, ctx, prof):
    data = read_profiles()
    data.setdefault(folder, {})[str(ctx)] = prof
    config.ecrire_atomique(PROFILES_FILE, json.dumps(data, ensure_ascii=False, indent=2))


class Tuner:
    """Un reglage a la fois. Utilise le moteur de test du Labo (port 8091) : les tests attendent la fin."""

    def __init__(self, engine, log):
        self.engine, self.log = engine, log
        self.state = None
        self._cancel = False
        self._lock = threading.Lock()

    def active(self):
        return bool(self.state and self.state.get("status") == "en cours")

    def status(self):
        with self._lock:
            return json.loads(json.dumps(self.state)) if self.state else None

    def cancel(self):
        self._cancel = True

    def start(self, model_key, ctx, stop_hub, runner_busy):
        if self.active():
            raise ValueError("un réglage est déjà en cours")
        if runner_busy:
            raise ValueError("des tests sont en cours : attendez la fin ou annulez-les")
        m = gguf.find(model_key)
        if not m:
            raise ValueError("modèle introuvable")
        folder = Path(m["path"]).parent.name.lower()
        if server_key(m["path"]) is None:
            raise ValueError("ce modèle n'est pas dans le dossier des modèles du hub (HuggingFace)")
        if folder in BUILTIN:
            raise ValueError("ce modèle Qwen4 est déjà réglé à la main dans le serveur (cache d'experts, MTP) : rien à faire")
        ctx = int(ctx)
        if ctx not in CTX_PROFILES:
            raise ValueError("contexte inconnu")
        if not stop_hub and sysinfo.hub_server().get("running"):
            raise ValueError("le serveur Qwen du hub occupe la carte graphique : acceptez de l'arrêter pendant le réglage, ou arrêtez-le depuis le hub")
        self._cancel = False
        self.state = {"status": "en cours", "model": m["name"], "key": m["key"], "folder": folder, "ctx": ctx,
                      "phase": "préparation", "trials": [], "done": 0, "total": 0, "best": None, "error": None,
                      "started": time.time(), "finished": None}
        threading.Thread(target=self._run, args=(m, ctx, stop_hub), daemon=True).start()
        return self.status()

    def _set(self, **kw):
        with self._lock:
            self.state.update(kw)

    def _candidates(self, m):
        layers = int(m.get("layers") or 0)
        cands = [{"label": "automatique (--fit)", "ngl": None, "n_cpu_moe": 0}]
        if not layers:
            return cands
        if (m.get("experts") or 0) > 1:
            # MoE : attention de toutes les couches sur la carte, experts de N couches sur le processeur
            # (moins d'experts sur le processeur = plus rapide, tant que la memoire de la carte suit)
            seen = set()
            for f in (1.0, 0.85, 0.7, 0.55, 0.4, 0.25, 0.0):
                n = int(round(layers * f))
                if n not in seen:
                    seen.add(n)
                    cands.append({"label": f"attention sur la carte, experts de {n} couches sur le processeur",
                                  "ngl": 99, "n_cpu_moe": n})
        else:
            for f in (1.0, 0.85, 0.7, 0.55, 0.4):
                n = max(1, int(round(layers * f)))
                cands.append({"label": f"{n} couches sur {layers} sur la carte", "ngl": n if f < 1 else 99, "n_cpu_moe": 0})
        return cands

    def _run(self, m, ctx, stop_hub):
        from .runner import hub_stop
        try:
            if sysinfo.hub_server().get("running"):
                if not stop_hub:
                    raise RuntimeError("le serveur Qwen du hub occupe la carte graphique : cochez « arrêter le serveur Qwen » ou arrêtez-le depuis le hub")
                self._set(phase="arrêt du serveur Qwen du hub")
                hub_stop(self.log)
            self.engine.stop()
            kv, ub = CTX_PROFILES[ctx]
            cands = self._candidates(m)
            self._set(total=len(cands), phase="essais")
            filler = S.filler(int(min(6000, ctx // 2) * S.CHARS_PER_TOKEN), 7)
            vram_total = (sysinfo.gpu() or {}).get("vram_total") or 8.0
            best_pp = 0
            for i, c in enumerate(cands):
                if self._cancel:
                    raise RuntimeError("annulé")
                self._set(phase=f"essai {i + 1}/{len(cands)} : {c['label']}")
                opts = {"ctx": ctx, "kv_type": kv, "ubatch": ub, "flash": "on", "threads": config.load_settings()["threads"], "reasoning": "off",
                        "ngl": "auto" if c["ngl"] is None else c["ngl"], "n_cpu_moe": c["n_cpu_moe"] or "",
                        "extra_args": "--batch-size 4096" + (" --fit-target 1536" if c["ngl"] is None else "")}
                t = dict(c, ok=False)
                try:
                    load = self.engine.start(m, opts, cancel=lambda: self._cancel, timeout=600)
                    time.sleep(1.5)
                    g = sysinfo.gpu() or {}
                    r = eng.chat(self.engine.base + "/v1", {
                        "model": "labo-test", "max_tokens": 160, "temperature": 0, "ignore_eos": True, "cache_prompt": False,
                        "chat_template_kwargs": {"enable_thinking": False},
                        "messages": [{"role": "user", "content": filler + "\n\nRésume ce texte en une phrase."}]},
                        timeout=900, cancel=lambda: self._cancel)
                    t.update(ok=True, load=round(load, 1), pp=round(r["pp_tps"] or 0, 1), tg=round(r["tg_tps"] or 0, 1),
                             vram=g.get("vram_used"), offload=self.engine.info.get("offload"))
                    # memoire de la carte pleine : Windows deborde en memoire partagee (tres lent), resultat ecarte
                    t["overflow"] = bool(g.get("vram_used") and g["vram_used"] >= vram_total * 0.985)
                    best_pp = max(best_pp, t["pp"])
                except Exception as e:
                    if self._cancel:
                        raise RuntimeError("annulé")
                    t["error"] = str(e).splitlines()[0][:200]
                finally:
                    self.engine.stop()
                with self._lock:
                    self.state["trials"].append(t)
                    self.state["done"] = i + 1
                self.log(f"Réglage serveur : {c['label']} → " + (f"écriture {t['tg']} j/s, lecture {t['pp']} j/s" if t.get("ok") else "échec"))
                # MoE : si on deborde ou echoue en mettant plus d'experts sur la carte, inutile d'aller plus loin
                if c["ngl"] is not None and (not t.get("ok") or t.get("overflow")) and i > 1 and c["n_cpu_moe"]:
                    break
                # modele dense : les essais sont du plus au moins de couches sur la carte, le premier qui tient est le bon
                if c["ngl"] is not None and not c["n_cpu_moe"] and t.get("ok") and not t.get("overflow") and (m.get("experts") or 0) <= 1:
                    break
            ok = [t for t in self.state["trials"] if t.get("ok") and not t.get("overflow") and t["pp"] >= 0.5 * best_pp]
            if not ok:
                raise RuntimeError("aucun essai n'a fonctionné à ce contexte (modèle trop gros pour la carte et la RAM ?)")
            best = max(ok, key=lambda t: (t["tg"], t["pp"]))
            prof = {"ngl": best["ngl"], "n_cpu_moe": best["n_cpu_moe"], "tg": best["tg"], "pp": best["pp"],
                    "vram": best.get("vram"), "libelle": best["label"], "date": time.strftime("%Y-%m-%d %H:%M"),
                    "modele": m["name"]}
            _save_profile(self.state["folder"], ctx, prof)
            self.log(f"Réglage serveur enregistré pour {m['name']} à {ctx // 1024}k : {best['label']}")
            self._set(status="terminé", phase="terminé", best=prof, finished=time.time())
        except Exception as e:
            self.engine.stop()
            st = "annulé" if self._cancel else "erreur"
            self.log(f"Réglage serveur {st} : {e}")
            self._set(status=st, phase=st, error=str(e)[:400], finished=time.time())
