"""Épreuves pratiques : modèles sans accès aux outils personnels, résultats vérifiés."""
import json
import statistics
import time

from . import engine, programs, godot_bench
from .native_bench import NativeBench
from .mcp_bench import McpBench

SESSIONS = {"outils_reels": NativeBench, "mcp_reel": McpBench}
LANGUAGES = {"code_integral": programs, "godot_4": godot_bench}
SUITES = (*SESSIONS, *LANGUAGES)


def _json(obj):
    return json.dumps(obj, ensure_ascii=False, sort_keys=True)


def _label(step):
    return step["name"] + "(" + _json(step["args"]) + ")" + (" → erreur" if step["error"] else "")


def _interaction(session, spec, payload, ask, transcript):
    payload["tools"] = session.tools
    if getattr(session, "version", None):
        transcript.append("MCP " + session.version + " · " + ", ".join(t["function"]["name"] for t in session.tools))
    steps = []
    answer = ""
    for turn in range(5):
        out = ask()
        calls = out["tool_calls"]
        if not calls:
            answer = out["text"].strip()
            transcript.append("Réponse · " + answer)
            break
        if len(calls) != 1 or turn == 4:
            transcript.append("Appels refusés · " + _json(calls)[:1000])
            return 0., "Un seul appel par tour, dans la limite de quatre appels."
        name, args = calls[0]["name"], calls[0]["arguments"]
        reply = session.call(name, args)
        text = reply["content"][0]["text"]
        step = dict(name=name, args=args, error=bool(reply.get("isError")))
        steps.append(step)
        transcript.extend(["→ " + _label(step), "← " + text])
        call_id = f"call_{turn + 1}"
        payload["messages"].extend([
            {"role": "assistant", "content": out["text"] or "", "tool_calls": [
                {"id": call_id, "type": "function", "function": {"name": name, "arguments": _json(args)}}]},
            {"role": "tool", "tool_call_id": call_id, "name": name, "content": text}])
    correct = _json(steps) == _json(spec["steps"])
    final = answer == spec["answer"]
    notes = [f"{len(steps)} appel(s) · séquence exacte" if correct else "Séquence ou arguments incorrects",
             "réponse exacte" if final else "réponse incorrecte"]
    if not correct:
        notes.append("Attendu\n" + ("\n".join(map(_label, spec["steps"])) or "aucun appel"))
    return float(correct and final), " · ".join(notes)


def run(row, test, base, payload, key, timeout, cancel):
    spec = test["eval"]
    transcript, turns = [], []
    start = time.monotonic()

    def ask():
        if cancel():
            raise RuntimeError("annulé")
        out = engine.chat(base, payload, key, timeout=timeout, cancel=cancel)
        turns.append(out)
        return out

    try:
        if row["suite"] in LANGUAGES:
            evaluator = LANGUAGES[row["suite"]]
            payload.pop("tools", None)
            out = ask()
            transcript.append(out["text"])
            if cancel():
                raise RuntimeError("annulé")
            if out["tool_calls"]:
                score, detail = 0., "Un fichier source sans appel d’outil était demandé."
            else:
                score, detail = evaluator.evaluate(out["text"], spec["cases"])
            n = len(spec["cases"])
            row.update(cases=n, strict_cases=round(score*n), functional_cases=round(score*n))
            if not out["tool_calls"] and not cancel():
                try:
                    row["functional_cases"], extra = evaluator.diagnostic(out["text"], spec["cases"], score)
                    detail += extra
                except Exception:
                    detail += "\nDiagnostic sans balises indisponible."
        else:
            row["expected"] = spec["answer"]
            with SESSIONS[row["suite"]]() as session:
                score, detail = _interaction(session, spec, payload, ask, transcript)
        if any(t.get("finish") == "length" for t in turns):
            detail += "\nRéponse coupée à la limite des jetons."
        row.update(score=score, passed=score == 1, detail=detail)
    finally:
        row.update(output="\n".join(transcript), duration=time.monotonic() - start)
        if turns:
            row["ttft"] = turns[0].get("ttft")
            for k in ("prompt_tokens", "completion_tokens"):
                row[k] = sum(t.get(k) or 0 for t in turns)
            for k in ("pp_tps", "tg_tps"):
                rates = [t[k] for t in turns if t.get(k)]
                row[k] = statistics.median(rates) if rates else None
