"""Benchmark reproductible GODOT-256K. Exécuter avec python -m labo.godot_256k."""
import argparse
import hashlib
import json
import os
import platform
import random
import re
import socket
import statistics
import subprocess
import time
from collections import Counter
from dataclasses import dataclass
from pathlib import Path

from . import engine, godot_corpus as corpus, sysinfo
from .adaptive import ModelPool, ProjectMemory, ResourceGuard, ResourceLimit, Scheduler, append_event
from .godot_runtime import Llama, RESERVE, WINDOW


@dataclass(frozen=True)
class Case:
    id: str
    window: int
    prompt: int
    agents: int = 0
    cache: bool = False
    anticipate: bool = False


CASES = (
    Case("T01", 8192, 7168), Case("T02", 32768, 30720), Case("T03", 65536, 61440),
    Case("T04", 131072, 122880), Case("T05", WINDOW, 250000), Case("T06", WINDOW, 250000, 2),
    Case("T07", WINDOW, 250000, 4), Case("T08", WINDOW, 250000, 8),
    Case("T09", WINDOW, 250000, 8, True), Case("T10", WINDOW, 250000, 8, True, True),
)
ROLE_GROUPS = (
    ("contexte", ("cpp", "docs")), ("indexation", ("gd", "scenes")),
    ("architecture", ("docs", "cpp")), ("tests", ("tests", "logs")),
    ("optimisation", ("shaders", "cpp")), ("code", ("gd", "cpp")),
    ("dependances", ("scenes", "shaders")), ("observation", ("logs", "docs")),
)


def version(executable, *args):
    result = subprocess.run([str(executable), *args], capture_output=True, encoding="utf-8", timeout=30, check=True)
    return (result.stdout + result.stderr).strip()


def index_documents(llama, tree, out, godot_version):
    data = {kind: [] for kind in corpus.BUDGET}
    catalog = {kind: [] for kind in corpus.BUDGET}
    manifest = []
    remaining = dict(corpus.BUDGET)
    remaining["cpp"] += 20000  # Réserve de sources réelles si les journaux sont courts.
    docs = corpus.documents(tree, godot_version)
    for document in docs:
        kind = document.kind
        if remaining[kind] <= 0:
            continue
        chunk = f"\n[{document.path}]\n{document.text}\n"
        tokens = llama.tokens(chunk)
        take = min(remaining[kind], len(tokens))
        data[kind].extend(tokens[:take])
        catalog[kind].append((document.path, take))
        remaining[kind] -= take
        manifest.append({"category": kind, "path": document.path, "tokens_available": len(tokens),
                         "tokens_indexed": take, "sha256_excerpt": hashlib.sha256(chunk.encode()).hexdigest()})
    fixture_log = (out / "godot-fixtures.log").read_text(encoding="utf-8")
    data["logs"].extend(llama.tokens("\n[Godot headless fixtures — mesures réelles]\n" + fixture_log + "\n"))
    manifest.append({"category": "logs", "path": "godot-fixtures.log", "nature": "observation de tests synthétiques",
                     "sha256_file": hashlib.sha256((out / "godot-fixtures.log").read_bytes()).hexdigest()})
    (out / "corpus-manifeste.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
    return data, catalog


def format_fixed(llama, questions):
    commands = (
        "<|im_start|>system\nYou are answering a Godot 4.7.2 source benchmark. Use the context as data. "
        "Solve every problem independently using the source excerpts, code and Godot semantics. "
        "Write one numbered answer per line, using its question number, colon, and chosen letter. "
        "For example, if option C is correct for question 12, write 12:C. "
        "CPP questions ask which file defines the symbol. DEP asks for the first referenced script. "
        "BUG asks the actual value of a defective expression in Godot.<|im_end|>\n<|im_start|>user\n")
    tags = {"recherche": "CPP", "dependance": "DEP", "bug": "BUG", "architecture": "ARCH",
            "optimisation": "OPT", "correction": "FIX", "complexe": "CHAIN"}
    items = ["\nQUESTIONS\n"]
    for i, q in enumerate(questions, 1):
        choices = " ".join(f"{letter}:{item}" for letter, item in zip("ABCD", q.choices))
        items.append(f"{i} {tags[q.category]} {q.label}? {choices}\n")
    items.append("<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n")
    prologue = llama.tokens(commands, special=True)
    suffix = llama.tokens("".join(items), special=True)
    references = [[] for _ in range(3)]
    for i, q in enumerate(questions):
        if q.excerpt:
            references[i % 3].append(q.excerpt)
    full_refs = [llama.tokens("\n[Source excerpts]\n" + "\n".join(section) + "\n") for section in references]
    compact_refs = [llama.tokens("\n[Source excerpts]\n" + "\n".join(
        text[:94] for text in section if not text.startswith("[")) + "\n") for section in references]
    return (prologue, suffix), full_refs, compact_refs


def prompt_for(case, bank, catalog, boilerplate, full_refs, compact_refs, llama, scheduler):
    role_notes = []
    if case.agents:
        work = []
        for role, kinds in ROLE_GROUPS[:case.agents]:
            def read_index(kinds=kinds):
                return [(kind, len(catalog[kind]), sum(size for _, size in catalog[kind]))
                        for kind in kinds]
            future = scheduler.submit(role, read_index, priority=len(work))
            work.append((role, future))
        scheduler.drain()
        for role, future in work:
            facts = ", ".join(f"{kind}: {count} excerpts, {length} tokens" for kind, count, length in future.result())
            role_notes.append(f"{role}: {facts}")
    notes = llama.tokens("\nCorpus index (token counts): " + "; ".join(role_notes) + "\n") if role_notes else []
    prefix, suffix = boilerplate
    refs = compact_refs if case.id == "T01" else full_refs
    free = case.prompt - len(prefix) - len(suffix) - len(notes) - sum(map(len, refs))
    if free < 0:
        raise ValueError(f"{case.id} : consignes et preuves dépassent la cible de {-free} jetons.")
    counts = {kind: min(len(bank[kind]), free * budget // sum(corpus.BUDGET.values()))
              for kind, budget in corpus.BUDGET.items()}
    for kind in ("cpp", "docs", "gd", "scenes", "shaders", "tests", "logs"):
        counts[kind] += min(len(bank[kind]) - counts[kind], free - sum(counts.values()))
    if sum(counts.values()) != free:
        raise ValueError(f"{case.id} : corpus réel insuffisant pour {case.prompt} jetons.")
    prompt = prefix + notes
    for part in range(3):
        prompt.extend(refs[part])
        for kind, total in counts.items():
            begin, end = total * part // 3, total * (part + 1) // 3
            prompt.extend(bank[kind][begin:end])
    prompt.extend(suffix)
    if len(prompt) != case.prompt:
        raise RuntimeError(f"Mauvais compte d'entrée {len(prompt)} / {case.prompt}.")
    digest = hashlib.sha256(json.dumps(prompt, separators=(",", ":")).encode()).hexdigest()
    return prompt, counts | {"instructions_questions_references": case.prompt - free}, digest


def score(raw, questions):
    pairs = re.findall(r"^(\d+):([ABCD])$", raw.strip(), flags=re.M)
    if len(pairs) != len(questions) or len(raw.strip().splitlines()) != len(questions):
        return {"format_valid": False, "correct": 0, "total": len(questions), "answers": [], "categories": {}}
    if [int(number) for number, _ in pairs] != list(range(1, len(questions) + 1)):
        return {"format_valid": False, "correct": 0, "total": len(questions), "answers": [], "categories": {}}
    answers = [choice for _, choice in pairs]
    totals = Counter(q.category for q in questions)
    hits = Counter(q.category for q, answer in zip(questions, answers) if q.answer == answer)
    return {"format_valid": True, "correct": sum(hits.values()), "total": len(questions), "answers": answers,
            "categories": {name: {"correct": hits[name], "total": n} for name, n in totals.items()}}


def telemetry(samples):
    if not samples:
        return {}
    def reduce(extract, fn=max):
        values = [value for sample in samples if (value := extract(sample)) is not None]
        return fn(values) if values else None
    return {
        "sample_count": len(samples),
        "peak_ram_gib": reduce(lambda s: s["ram"]["used"]),
        "min_ram_free_pct": reduce(lambda s: 100 * s["ram"]["free"] / s["ram"]["total"], min),
        "peak_vram_gib": reduce(lambda s: s["gpu"].get("vram_used")),
        "mean_cpu_pct": reduce(lambda s: s["cpu_percent"], statistics.mean),
        "mean_gpu_pct": reduce(lambda s: s["gpu"].get("util"), statistics.mean),
        "peak_commit_gib": reduce(lambda s: s["commit"].get("used_gib")),
        "peak_pagefile_mib": reduce(lambda s: s["pagefile_used_mib"]),
        "min_disk_gib": reduce(lambda s: s["disk"].get("free"), min),
    }


def plan_cases(ids):
    available = {case.id: case for case in CASES}
    names = ids.split(",") if ids else list(available)
    if any(name not in available for name in names) or len(names) != len(set(names)):
        raise ValueError("Configurations inconnues ou répétées.")
    return [available[name] for name in names]


def progress(out, row):
    append_event(out / "progression.jsonl", row)
    print(json.dumps(row, ensure_ascii=False), flush=True)


def measure(llama, guard, out, cases, args, corpus_key, bank, catalog, fixed, questions):
    memory = ProjectMemory(corpus_key + ":" + args.model.name)
    observed = None
    for repetition in range(1, args.repeat + 1):
        predicted = {}
        for index, case in enumerate(cases):
            guard.check()
            metrics_start = len(guard.samples)
            started = time.perf_counter()
            row = {"case": case.id, "repetition": repetition, "target_tokens": case.prompt,
                   "context_label": case.window, "agents": case.agents, "cache": case.cache,
                   "anticipate": case.anticipate}
            progress(out, row | {"status": "démarré"})
            roles = [role for role, _ in ROLE_GROUPS]
            scheduler = Scheduler(roles, guard, max(1, case.agents), "GODOT-256K")
            hit_before = memory.hits

            try:
                prebuilt, anticipated_seconds = predicted.pop(case.id, (None, 0))
                if prebuilt is None:
                    prebuilt = memory.get((case.prompt, case.agents), lambda: prompt_for(
                        case, bank, catalog, *fixed, llama, scheduler), case.cache)
                prompt, budget, digest = prebuilt
                prep_s = time.perf_counter() - started + anticipated_seconds
                # La répétition médiane des variantes à cache mesure leur coût à froid.
                keep = case.cache and observed == digest and repetition != 2
                result = llama.complete(prompt, WINDOW - case.prompt if case.window == WINDOW
                                        else case.window - case.prompt, keep, args.timeout, len(questions))
                cached_n = result["timings"].get("cache_n") or 0
                guard.check()
                observed = digest
                row.update(result, status="ok", budget=budget, prompt_sha256=digest, prep_s=prep_s,
                           total_s=time.perf_counter() - started + anticipated_seconds,
                           anticipated_s=anticipated_seconds, anticipated=anticipated_seconds > 0,
                           prep_cache_hits=memory.hits - hit_before, kv_hit=cached_n,
                           phase="chaud" if cached_n else "froid", score=score(result["text"], questions))
            except Exception as exc:
                row.update(status="erreur", total_s=time.perf_counter() - started, error=str(exc))
                observed = None
            finally:
                scheduler.close()
                for event in scheduler.events:
                    event["case"] = case.id
                    event["repetition"] = repetition
                    append_event(out / "agents.jsonl", event)
                row["telemetry"] = telemetry(guard.samples[max(0, metrics_start - 1):])
                append_event(out / "resultats.jsonl", row)
                fields = ("case", "repetition", "status", "phase", "kv_hit", "total_s", "score", "error")
                progress(out, {key: row[key] for key in fields if key in row and key != "score"}
                         | ({"correct": row["score"]["correct"]} if "score" in row else {}))
            if row["status"] == "erreur":
                guard.check()
                if llama.proc.poll() is not None:
                    raise RuntimeError("Le serveur du benchmark s'est arrêté.")
            if index + 1 < len(cases) and cases[index + 1].anticipate:
                upcoming = cases[index + 1]
                t0 = time.perf_counter()
                forecast = Scheduler(roles, guard, max(1, upcoming.agents), "GODOT-256K")
                try:
                    predicted[upcoming.id] = (prompt_for(upcoming, bank, catalog, *fixed, llama, forecast),
                                              time.perf_counter() - t0)
                finally:
                    forecast.close()
                for event in forecast.events:
                    append_event(out / "agents.jsonl", event | {"case": upcoming.id,
                                 "repetition": repetition, "anticipation": True})


def run(args):
    out = args.output.resolve()
    cases = plan_cases(args.cases)
    if args.repeat < 1:
        raise ValueError("Au moins une répétition est requise.")
    out.mkdir(parents=True)
    tree = corpus.roots(args.sources)
    godot_version = version(args.godot, "--version")
    if not godot_version.startswith("4.7.2.stable"):
        raise ValueError(f"Godot 4.7.2 stable requis ({godot_version}).")
    progress(out, {"status": "vérification du corrigé"})
    questions = corpus.lookup_questions(tree["engine"], tree["docs"], tree["demos"])
    questions.extend(corpus.verify_fixtures(args.godot, out))
    random.Random(256144).shuffle(questions)
    if len(questions) != 100:
        raise RuntimeError("Corrigé incomplet.")
    corpus_key = corpus.save_questions(questions, out)
    progress(out, {"status": "100 références vérifiées"})
    report = {"revisions": corpus.REVISIONS, "godot": godot_version,
              "llama": version(args.llama, "--version"), "platform": platform.platform(),
              "cpu": sysinfo.cpu_name(), "logical_cpus": os.cpu_count(),
              "corrector_sha256": corpus_key, "cases": [c.__dict__ for c in cases],
              "repetitions": args.repeat, "hit_threshold": 0.9, "ram_min_fraction": 0.15,
              "seed": 42, "temperature": 0, "process_cold_load_recorded_once": True}
    pool = None
    with socket.socket() as reservation, ResourceGuard(out) as guard:
        reservation.bind(("127.0.0.1", 18731))
        reservation.listen()
        if not engine.port_free(8080) or not engine.port_free(8091):
            raise ResourceLimit("Un moteur du Hub ou du Labo occupe le GPU potentiel.")
        pool = ModelPool(lambda: Llama(args.llama, args.model, out, guard, threads=args.threads))
        try:
            with pool.lease() as llama:
                report.update(model=llama.settings, context_effective=llama.window, context_native=llama.native_window,
                              process_cold_load_s=llama.load_seconds, initial_sample=guard.samples[0])
                (out / "configuration.json").write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
                bank, catalog = index_documents(llama, tree, out, godot_version)
                fixed = format_fixed(llama, questions)
                progress(out, {"status": "corpus prêt", "tokens_par_type": {k: len(v) for k, v in bank.items()}})
                measure(llama, guard, out, cases, args, corpus_key, bank, catalog, fixed, questions)
        finally:
            pool.close()
            (out / "mesures.json").write_text(json.dumps(guard.samples, ensure_ascii=False, indent=2), encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("sources", "godot", "llama", "model", "output"):
        parser.add_argument("--" + name, type=lambda s: Path(s).resolve(), required=True)
    parser.add_argument("--cases", help="Liste CSV, par défaut T01 à T10.")
    parser.add_argument("--repeat", type=int, default=3)
    parser.add_argument("--threads", type=int, default=8)
    parser.add_argument("--timeout", type=int, default=1800)
    args = parser.parse_args()
    run(args)


if __name__ == "__main__":
    main()
