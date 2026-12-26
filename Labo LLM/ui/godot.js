"use strict";

const Godot = (() => {
  const restart = "Redémarre le Labo sur le PC pour lancer les tests Godot. Les résultats restent consultables.";
  const blocked = () => !S.sys.godot ? restart : S.sys.settings?.run_code === false
    ? "Active l’exécution du code dans les réglages pour tester les scripts Godot." : "";
  const summary = r => r.summary?.by_suite?.godot_4;
  const pending = r => ["en cours", "en attente"].includes(r.status);

  // Un essai en attente, interrompu ou sans note n’efface pas le dernier score complet.
  function latestScores(runs) {
    const models = new Map();
    for (const run of runs) {
      const row = summary(run);
      if (!run.suites?.includes("godot_4") && !row) continue;
      const key = run.model_key || run.model_name;
      const model = models.get(key) || {latest:run, scored:null};
      if (run.id > model.latest.id) model.latest = run;
      if (run.status === "terminé" && row?.n > 0 && row.scored === row.n &&
          Number.isFinite(row.score) && (!model.scored || run.id > model.scored.id)) {
        model.scored = run;
      }
      models.set(key, model);
    }
    const score = m => m.scored ? summary(m.scored).score : -1;
    return [...models.values()].sort((a,b) => score(b)-score(a) ||
      a.latest.model_name.localeCompare(b.latest.model_name,"fr",{numeric:true}));
  }

  function card({latest, scored}) {
    const r = scored || latest;
    const row = summary(r);
    const cases = row?.cases ?? row?.n * 6;
    const strict = row?.strict_cases ?? Math.round(row?.score * cases / 100);
    const diagnostic = row?.functional_cases;
    const state = latest.status === "terminé" ? "non évalué" : latest.status;
    return h(`<article class="card pr-card gd-card" data-run="${r.id}">
      <header><div><a href="#/run/${r.id}">${esc(r.model_name)}</a>
        <div class="muted small">#${r.id} · ${F.date(r.created)} · ${esc(r.quant || r.model_kind)}</div></div>
        ${scored ? `<strong>${F.score(row.score)}<small> / 100</small></strong>` : statusPill(state)}</header>
      ${scored ? `<div class="gd-metrics">
        <div><span>Cas réussis · brut</span><b>${strict}/${cases}</b></div>
        <div><span>Scripts réussis</span><b>${row.passed}/${row.n}</b></div>
      </div>
      <div class="gd-track"><i style="width:${row.score}%"></i></div>
      <p class="gd-diagnostic">Sans balises · hors note <b>${diagnostic == null ? "—" : diagnostic+"/"+cases}</b></p>` :
      `<p class="small muted">${pending(r) ? "Le score apparaîtra à la fin de l’exécution." : "Aucun score complet. Consulte le détail de l’exécution."}</p>`}
      ${row?.n ? `<button type="button" class="gd-files" data-domain="godot_4"
        aria-expanded="false" aria-controls="gd-${r.id}">Voir les scripts <span aria-hidden="true">⌄</span></button>
        <div class="pr-details" id="gd-${r.id}" hidden></div>` : ""}
      ${r.id !== latest.id ? `<p class="gd-recent small">Nouvel essai <a href="#/run/${latest.id}">#${latest.id} · ${esc(state)}</a></p>` : ""}
    </article>`);
  }

  async function page(el) {
    const reason = blocked();
    el.innerHTML = `<div class="head"><div><a class="small" href="#/results">← Résultats</a>
      <h1>Godot 4.7.2</h1><p>Dernier score complet par modèle, du plus élevé au plus faible.</p></div>
      ${S.sys.godot ? '<a class="btn primary" href="#/tests/godot">Préparer un test Godot</a>' : ""}</div>
      <div class="expert-hint"><b>5 scripts GDScript · 30 cas</b> · Godot exécute chaque fichier brut sur six cas dans Docker, sans interface graphique ni réseau. Chaque cas réussi compte autant.
        <details><summary>Comment lire les scores</summary>
          <p>Un script réussit si ses six cas passent. Seul le fichier brut compte pour la note sur 100.</p>
          <p>Le diagnostic sans balises Markdown indique combien de cas passent si l’on retire les balises autour du code. Ce résultat reste hors note.</p>
        </details></div>
      ${reason ? `<p class="muted" role="status">${esc(reason)}</p>` : ""}
      <div class="gd-status small" role="status"></div>
      <section class="pr-grid gd-grid" aria-label="Classement Godot"></section>`;
    const grid = $(".gd-grid",el), status = $(".gd-status",el);
    Pratique.bindDetails(grid);
    let next = 0, signature;
    async function refresh() {
      if (!el.isConnected || Date.now() < next) return;
      next = Infinity;
      try {
        const runs = await api.get("/runs");
        if (!el.isConnected) return;
        const models = latestScores(runs);
        const active = runs.filter(r=>pending(r) && r.suites?.includes("godot_4")).length;
        next = Date.now() + (active ? 5000 : 30000);
        const key = JSON.stringify([active, models.map(m=>[m.latest.id, m.latest.status, m.scored?.id])]);
        if (signature === key) return;
        signature = key;
        status.innerHTML = active ? `<a href="#/queue">${active} exécution${active>1?"s":""} à terminer · Voir la file →</a>` : "";
        if (!models.length) {
          grid.innerHTML = '<div class="card">Aucun test Godot enregistré.</div>';
          return;
        }
        const previous = new Map($$(".gd-card",grid).map(node=>[node.dataset.version,node]));
        grid.replaceChildren(...models.map(model=>{
          const version = [model.latest.id, model.latest.status, model.scored?.id].join("/");
          const node = previous.get(version) || card(model);
          node.dataset.version = version;
          return node;
        }));
      } catch (e) { next = Date.now()+10000; throw e; }
    }
    await refresh();
    loadContext(el, grid);
    if (el.isConnected) onLive(refresh);
  }

  async function loadContext(el, grid) {
    let response;
    try {
      response = await api.get("/godot-256k");
    } catch {
      // Une ancienne version du serveur peut précéder cette route.
      return;
    }
    if (!el.isConnected || !response.campaign) return;
    const {campaign} = response;
    const {summary} = campaign;
    const section = h('<section class="card gd-context" aria-label="Benchmark GODOT-256K"><h2>GODOT-256K</h2>' +
      '<p class="muted"></p><details><summary>Voir les mesures par configuration</summary><div style="overflow-x:auto">' +
      '<table><thead><tr><th>Test</th><th>Cache KV</th><th>Essais</th><th>Jetons d’entrée</th>' +
      '<th>Précision</th><th>Temps médian</th></tr></thead><tbody></tbody></table></div></details></section>');
    $("p",section).textContent = [
      campaign.model, F.n(campaign.context, 0) + " jetons",
      F.n(summary.ok, 0) + " / " + F.n(summary.planned, 0) + " essais terminés sans erreur"
    ].join(" · ");
    const table = $("tbody", section);
    for (const row of summary.by_case_phase) {
      const line = table.insertRow();
      const cells = [row.case, row.phase, F.n(row.n, 0), F.n(row.tokens, 0),
        F.n(row.accuracy * 100) + " %", F.n(row.total_s, 2) + " s"];
      for (const value of cells) line.insertCell().textContent = value;
    }
    grid.before(section);
  }

  return {page, blocked, restart};
})();
