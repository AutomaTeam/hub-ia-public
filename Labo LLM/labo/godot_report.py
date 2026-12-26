"""Produit le tableau de bord autonome d'une campagne GODOT-256K."""
import argparse
import csv
import html
import json
import os
import statistics
import tempfile
from collections import defaultdict
from pathlib import Path

from . import config

LATEST = config.DATA_DIR / "godot-256k" / "derniere-campagne.json"


def median(items):
    values = [value for value in items if value is not None]
    return statistics.median(values) if values else None


def read_rows(directory):
    path = directory / "resultats.jsonl"
    if not path.exists():
        return []
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line]


def summarize(configuration, rows):
    groups = defaultdict(list)
    for row in rows:
        if row.get("status") == "ok":
            groups[row["case"], row["phase"]].append(row)
    result = []
    for (case, phase), series in sorted(groups.items()):
        categories = sorted({category for row in series for category in row["score"]["categories"]})
        result.append({
            "case": case, "phase": phase, "n": len(series),
            "tokens": series[0]["tokens_evaluated"], "agents": series[0]["agents"],
            "accuracy": median(row["score"]["correct"] / row["score"]["total"] for row in series),
            "total_s": median(row["total_s"] for row in series),
            "ttft_s": median(row["ttft_s"] for row in series),
            "prep_s": median(row["prep_s"] for row in series),
            "prefill_tps": median(row["timings"].get("prompt_per_second") for row in series),
            "generation_tps": median(row["timings"].get("predicted_per_second") for row in series),
            "cache_tokens": median(row["kv_hit"] for row in series),
            "categories": {category: median(row["score"]["categories"][category]["correct"] /
                                            row["score"]["categories"][category]["total"] for row in series)
                           for category in categories},
        })
    phases = {(row["case"], row["phase"]): row for row in result}
    baseline = phases.get(("T05", "froid"))
    warm = phases.get(("T09", "chaud"))
    fast = phases.get(("T10", "chaud"))
    cached_prep = [row["prep_s"] for row in rows if row["case"] == "T09" and
                   row.get("status") == "ok" and row.get("prep_cache_hits", 0) > 0]
    minimum_ram = min((m for row in rows if (m := row.get("telemetry", {}).get("min_ram_free_pct")) is not None),
                      default=None)
    def gain(row, reference, field):
        if row is not None and reference is not None and reference[field] and row[field] is not None:
            return 100 * (1 - row[field] / reference[field])
        return None
    return {
        "completed": len(rows),
        "planned": len(configuration["cases"]) * configuration["repetitions"],
        "ok": sum(row.get("status") == "ok" for row in rows),
        "errors": sum(row.get("status") == "erreur" for row in rows),
        "min_available_ram_pct": minimum_ram,
        "max_accuracy": max((row["score"]["correct"] / row["score"]["total"] for row in rows if "score" in row),
                            default=None),
        "total_gain_t09_vs_t05_pct": gain(warm, baseline, "total_s"),
        "same_prompt_gain_t09_pct": gain(warm, phases.get(("T09", "froid")), "total_s"),
        "total_gain_t10_vs_t09_pct": gain(fast, warm, "total_s"),
        "cached_preparation_t09_s": median(cached_prep),
        "cached_preparation_t09_n": len(cached_prep),
        "warm_prep_gain_t09_vs_t08_pct": gain({"prep_s": median(cached_prep)},
                                              phases.get(("T08", "froid")), "prep_s"),
        "by_case_phase": result,
    }


STYLES = """
:root{color-scheme:light;--text:#152a24;--muted:#4e6059;--line:#d5dfd9;--paper:#fff;--bg:#edf3ee;--accent:#125945}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--text);font:16px/1.5 system-ui,sans-serif}
main{width:min(1200px,100%);margin:auto;padding:40px 24px}header{margin-bottom:24px}h1{font-size:clamp(2rem,4vw,3rem);margin:0}
h2{font-size:1.35rem;margin:0 0 12px}.note{color:var(--muted);max-width:85ch}.metrics{display:grid;grid-template-columns:repeat(auto-fit,minmax(170px,1fr));gap:12px}
.metric,section.panel{border:1px solid var(--line);border-radius:14px;background:var(--paper);padding:17px}
.metric strong{display:block;color:var(--accent);font-size:1.7rem;font-variant-numeric:tabular-nums}
.panel{margin-top:20px}.filters{display:flex;flex-wrap:wrap;gap:14px;margin:12px 0}
label{display:flex;align-items:center;gap:8px}select{font:inherit;border:1px solid #80968b;border-radius:6px;padding:4px 8px;color:inherit;background:white}
.scroll{overflow:auto}table{width:100%;border-collapse:collapse;font-variant-numeric:tabular-nums}
th,td{text-align:right;padding:8px 10px;border-bottom:1px solid var(--line);white-space:nowrap}th:first-child,td:first-child{text-align:left}
tbody tr:hover{background:#f1f8f2}td.status,th.status{text-align:left}a{color:var(--accent)}
dl{display:grid;grid-template-columns:max-content auto;gap:4px 12px}dt{font-weight:600}dd{margin:0;overflow-wrap:anywhere}
@media(max-width:600px){main{padding:24px 12px}dl{grid-template-columns:1fr}dd{margin-bottom:10px}.panel{padding:12px}}
"""

SCRIPT = """
const data = JSON.parse(document.getElementById("data").textContent)
const n = (value, digits = 1) => value == null ? "—" : new Intl.NumberFormat("fr-FR", {maximumFractionDigits: digits}).format(value)
const percent = (value, scale = 1) => value == null ? "—" : n(value * scale) + " %"
const element = id => document.getElementById(id)
const opt = value => new Option(value, value)
const categories = {
  recherche: "Recherche", dependance: "Dépendances", bug: "Défauts", architecture: "Architecture",
  optimisation: "Optimisation", correction: "Correctifs", complexe: "Analyse complexe"
}
function addRow(table, values) {
  const row = table.insertRow()
  for (const [i, value] of values.entries()) {
    const cell = row.insertCell()
    cell.textContent = value
    if (i === 3 && table.id === "runs") cell.className = "status"
  }
}
function render() {
  const phase = element("phase").value
  const config = element("config").value
  const selected = row => (!phase || row.phase === phase) && (!config || row.case === config)
  const summary = element("summary")
  summary.replaceChildren()
  data.summary.by_case_phase.filter(selected).forEach(row => addRow(summary, [
    row.case, row.phase, n(row.n, 0), n(row.tokens, 0), n(row.agents, 0), percent(row.accuracy,100),
    n(row.total_s, 3), n(row.ttft_s, 3), n(row.prep_s, 3), n(row.prefill_tps), n(row.generation_tps), n(row.cache_tokens, 0)
  ]))
  const quality = element("quality")
  quality.replaceChildren()
  data.summary.by_case_phase.filter(selected).forEach(row => addRow(quality, [
    row.case, row.phase, ...Object.keys(categories).map(category => percent(row.categories[category],100))
  ]))
  const runs = element("runs")
  runs.replaceChildren()
  data.runs.filter(selected).forEach(row => {
    const m = row.telemetry || {}
    addRow(runs, [
      row.case, n(row.repetition,0), row.phase || "—", row.error || row.status || "interrompu",
      row.score ? n(row.score.correct,0) + "/" + n(row.score.total,0) : "—",
      n(row.total_s,3), n(m.peak_ram_gib), n(m.peak_vram_gib), percent(m.mean_cpu_pct),
      percent(m.mean_gpu_pct), n(m.peak_pagefile_mib), n(m.min_disk_gib)
    ])
  })
}
for (const row of data.cases) element("config").add(opt(row.id))
element("config").addEventListener("change", render)
element("phase").addEventListener("change", render)
render()
"""


def compare_diagnostic(directory, baseline):
    rows = [row for row in read_rows(directory) if row.get("status") == "ok"]
    if len(rows) != 1:
        raise ValueError("Le diagnostic doit contenir exactement un essai réussi.")
    run = rows[0]
    comparable = [row for row in baseline if row.get("case") == run["case"] and row.get("phase") == run["phase"]
                  and row.get("prompt_sha256") == run["prompt_sha256"]]
    if not comparable:
        raise ValueError("Aucun essai de référence avec le même prompt et la même phase.")
    settings = json.loads((directory / "configuration.json").read_text(encoding="utf-8"))
    return {"case": run["case"], "tokens": run["tokens_evaluated"], "model": settings["model"]["model"],
            "correct": run["score"]["correct"], "questions": run["score"]["total"], "total_s": run["total_s"],
            "baseline_correct": median(row["score"]["correct"] for row in comparable),
            "baseline_total_s": median(row["total_s"] for row in comparable), "baseline_n": len(comparable)}


def make_report(directory, output, diagnostic=None):
    configuration = json.loads((directory / "configuration.json").read_text(encoding="utf-8"))
    rows = read_rows(directory)
    summary = summarize(configuration, rows)
    diagnostic_html = ""
    if diagnostic is not None:
        d = compare_diagnostic(diagnostic, rows)
        summary["diagnostic"] = d
        token_count = f'{d["tokens"]:,}'.replace(",", "\u202f")
        diagnostic_html = (
            '<section class="panel"><h2>Diagnostic avec un modèle plus grand</h2>'
            f'<p>{html.escape(d["model"])} a obtenu <b>{d["correct"]} / {d["questions"]}</b> en '
            f'{d["total_s"]:.2f} s sur {html.escape(d["case"])} ({token_count} jetons). '
            f'À prompt identique, la médiane des {d["baseline_n"]} essais de référence est de '
            f'{d["baseline_correct"]:.0f} / {d["questions"]} en {d["baseline_total_s"]:.2f} s.</p></section>'
        )
    output.mkdir(parents=True, exist_ok=True)
    (output / "synthese-godot-256k.json").write_text(json.dumps(summary, indent=2, ensure_ascii=False) + "\n",
                                                   encoding="utf-8")
    fields = ("case", "phase", "n", "tokens", "agents", "accuracy", "total_s", "ttft_s", "prep_s",
              "prefill_tps", "generation_tps", "cache_tokens")
    with (output / "comparatif-godot-256k.csv").open("w", newline="", encoding="utf-8-sig") as file:
        writer = csv.DictWriter(file, fields, delimiter=";", extrasaction="ignore")
        writer.writeheader()
        writer.writerows(summary["by_case_phase"])
    cards = [
        ("Essais terminés", f'{summary["completed"]} / {summary["planned"]}'),
        ("Meilleure précision", pct(summary["max_accuracy"], 100)),
        ("Gain T09 à chaud face à T05", pct(summary["total_gain_t09_vs_t05_pct"])),
        ("Réserve RAM minimale", pct(summary["min_available_ram_pct"])),
    ]
    cards_html = "".join(f'<div class="metric"><span>{label}</span><strong>{value}</strong></div>'
                         for label, value in cards)
    model = configuration.get("model", {})
    context = f'{configuration["context_effective"]:,}'.replace(",", "\u202f")
    data = {"summary": summary, "runs": rows, "cases": configuration["cases"]}
    data_json = json.dumps(data, ensure_ascii=False).replace("<", "\\u003c")
    html_output = f"""<!doctype html>
<html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>GODOT-256K · Résultats</title><style>{STYLES}</style></head>
<body><main><header><h1>GODOT-256K</h1>
<p class="note">{html.escape(model.get("model", "Modèle inconnu"))} · {html.escape(configuration["godot"])}
· {context} jetons de fenêtre effective</p></header>
<div class="metrics">{cards_html}</div>
<section class="panel"><h2>Comparatif des configurations</h2>
<p class="note">Les temps totaux comprennent la préparation et le travail des agents.
Une phase chaude réutilise des jetons du cache KV. Les médianes sont calculées par configuration et par phase.</p>
<div class="filters"><label>Configuration <select id="config"><option value="">Toutes</option></select></label>
<label>Phase <select id="phase"><option value="">Toutes</option><option>froid</option><option>chaud</option></select></label></div>
<div class="scroll" tabindex="0" role="region" aria-label="Comparatif des configurations"><table><thead><tr><th>Test</th><th>Phase</th><th>Essais</th><th>Jetons d’entrée</th>
<th>Agents</th><th>Précision</th><th>Total (s)</th><th>1er jeton (s)</th><th>Préparation (s)</th>
<th>Prérempl. (j/s)</th><th>Génération (j/s)</th><th>Jetons KV</th></tr></thead><tbody id="summary"></tbody></table></div></section>
<section class="panel"><h2>Précision par catégorie</h2>
<div class="scroll" tabindex="0" role="region" aria-label="Précision par catégorie"><table><thead><tr><th>Test</th><th>Phase</th><th>Recherche</th><th>Dépendances</th>
<th>Défauts</th><th>Architecture</th><th>Optimisation</th><th>Correctifs</th><th>Analyse complexe</th></tr></thead>
<tbody id="quality"></tbody></table></div></section>
<section class="panel"><h2>Essais et ressources</h2>
<div class="scroll" tabindex="0" role="region" aria-label="Essais et ressources"><table><thead><tr><th>Test</th><th>Répétition</th><th>Phase</th><th class="status">État</th>
<th>Score</th><th>Total (s)</th><th>RAM max (Gio)</th><th>VRAM max (Gio)</th><th>CPU moyen</th>
<th>GPU moyen</th><th>Fichier d’échange max (Mio)</th><th>Disque min (Gio)</th></tr></thead><tbody id="runs"></tbody></table></div></section>
<section class="panel"><h2>Protocole</h2><dl>
<dt>Processeur</dt><dd>{html.escape(configuration["cpu"])}</dd>
<dt>Cache KV</dt><dd>{html.escape(model.get("kv_type", "—"))}</dd>
<dt>Chargement du modèle</dt><dd>{configuration.get("process_cold_load_s", 0):.2f} s au démarrage</dd>
<dt>Évaluation</dt><dd>100 questions numérotées. Le corrigé distingue sept catégories et 30 cas Godot exécutés dans un projet de test.</dd>
<dt>Périmètre</dt><dd>Les agents de cette campagne sont des tâches L0 de lecture du corpus. Les correctifs sont des choix de fragments vérifiés par Godot.</dd>
<dt>Gains</dt><dd>T09 à chaud face à T09 à froid, à prompt identique {pct(summary["same_prompt_gain_t09_pct"])}.
Préparation T09 avec cache de préparation face à T08 {pct(summary["warm_prep_gain_t09_vs_t08_pct"])}.
Temps total T10 face à T09 à chaud {pct(summary["total_gain_t10_vs_t09_pct"])}.</dd>
<dt>Données</dt><dd><a href="comparatif-godot-256k.csv">Comparatif CSV</a> · <a href="synthese-godot-256k.json">Synthèse JSON</a></dd>
</dl></section>{diagnostic_html}</main>
<script type="application/json" id="data">{data_json}</script><script>{SCRIPT}</script>
</body></html>"""
    (output / "rapport-godot-256k.html").write_text(html_output, encoding="utf-8")
    return summary


def pct(value, scale=1):
    return "—" if value is None else f"{value * scale:.1f}".replace(".", ",") + " %"


def publish(directory, summary):
    settings = json.loads((directory / "configuration.json").read_text(encoding="utf-8"))
    card = {"godot": settings["godot"], "model": settings["model"]["model"],
            "context": settings["context_effective"], "summary": summary}
    LATEST.parent.mkdir(parents=True, exist_ok=True)
    file = tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=LATEST.parent, delete=False)
    tmp = Path(file.name)
    try:
        with file:
            json.dump(card, file, ensure_ascii=False)
        os.replace(tmp, LATEST)
    finally:
        tmp.unlink(missing_ok=True)


def latest():
    try:
        return json.loads(LATEST.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("campaign", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--publish", action="store_true", help="Afficher la synthèse dans le Labo local.")
    parser.add_argument("--diagnostic", type=Path, help="Ajouter un essai mené avec le même prompt.")
    args = parser.parse_args()
    summary = make_report(args.campaign, args.output, args.diagnostic)
    if args.publish:
        publish(args.campaign, summary)


if __name__ == "__main__":
    main()
